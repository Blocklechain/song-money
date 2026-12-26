/**
 * Ranked-session orchestration (SPEC §16). Opens an authenticated, chart-bound
 * session and reads one back. Thin: binding is pure (`binding.ts`) and all IO is
 * behind `SessionStore`.
 */
import { AppError } from "@songmoney/shared";
import type { RankedSession, RankedSessionStart } from "@songmoney/contracts";
import { logger } from "../../logger.js";
import { emitAnalyticsEvent } from "../analytics/emit.js";
import { bindStart } from "./binding.js";
import {
  rankedRateLimiter,
  rankedRateLimits,
  rateLimitKeys,
  type RankedRateLimits,
  type RateLimiter,
} from "./rate-limit.js";
import { supabaseSessionStore, type CurrentChart, type SessionRow, type SessionStore } from "./store.js";

function toRankedSession(row: SessionRow, chart: CurrentChart): RankedSession {
  return {
    session_id: row.id,
    user_id: row.user_id,
    song_id: row.song_id,
    chart_id: row.chart_id,
    difficulty: row.difficulty,
    chart_version: chart.chart_version,
    chart_content_hash: chart.content_hash,
    note_count: chart.note_count,
    max_score: chart.max_score,
    ranked: true,
    status: row.status,
    started_at: row.started_at,
    server_time: new Date().toISOString(),
  };
}

/**
 * Open a ranked session bound to the current published chart for
 * `(song_id, difficulty, chart_version)` (SPEC §16). Rejects a stale version.
 *
 * Per-user session-creation rate limiting (SPEC §16, docs/LEADERBOARDS.md §5) is
 * applied FIRST, before any read or insert: opening sessions is the cheapest way
 * to probe the catalog, so the limit is enforced up front and an over-limit
 * caller is rejected with `429 rate_limited` (limits are config — see
 * `rate-limit.ts`). The limiter is injectable so the shared store (rootLevelNeed)
 * can be swapped in without touching this orchestration.
 */
export async function startRankedSession(
  userId: string,
  req: RankedSessionStart,
  store: SessionStore = supabaseSessionStore(),
  limiter: RateLimiter = rankedRateLimiter(),
  limits: RankedRateLimits = rankedRateLimits(),
): Promise<RankedSession> {
  const rl = await limiter.consume(rateLimitKeys.session(userId), limits.session);
  if (!rl.allowed) {
    throw new AppError("rate_limited", "Too many ranked sessions started; slow down and retry.", {
      retry_after_ms: rl.retryAfterMs,
      limit: rl.limit,
    });
  }

  const current = await store.currentPublishedChart(req.song_id, req.difficulty);
  const seed = bindStart(userId, req, current);
  const row = await store.insertSession(seed);
  logger().info("session.start", { sessionId: row.id, userId, songId: req.song_id, difficulty: req.difficulty });
  // Analytics producer (SPEC §12 / PHASE6 §1): a `play_start` for the ranked
  // attempt. Server-recorded; never throws, never blocks the session result.
  await emitAnalyticsEvent(
    { kind: "play_start", song_id: row.song_id, artist_id: current!.artist_id ?? null, campaign_id: null, props: {} },
    userId,
  );
  return toRankedSession(row, current!);
}

/** Read a session the caller owns. */
export async function getSession(
  userId: string,
  sessionId: string,
  store: SessionStore = supabaseSessionStore(),
): Promise<RankedSession> {
  const row = await store.getSession(sessionId);
  if (!row) throw AppError.notFound("Session not found");
  if (row.user_id !== userId) throw AppError.forbidden("Not your session");
  // Read back the PINNED chart (the version the session is bound to), not the
  // current one — a newer version may have been published since (SPEC §16).
  const pinned = await store.chartById(row.chart_id);
  if (!pinned) throw AppError.notFound("Chart no longer available");
  return toRankedSession(row, pinned);
}
