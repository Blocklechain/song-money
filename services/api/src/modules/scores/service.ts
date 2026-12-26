/**
 * Score-submission orchestration (SPEC §16). Ties the pieces together:
 *   session ownership + state → dedupe → load published chart → recompute →
 *   disposition (flags / mismatch) → atomic commit → authoritative result.
 * The client's numbers are never trusted for ranking.
 */
import { AppError } from "@songmoney/shared";
import type {
  AnalyticsEventInput,
  Chart,
  ProgressionAwardEvent,
  ProgressionAwardResult,
  ScoreRecomputeResult,
  ScoreSubmission,
  SubmissionResult,
  ShareableResult,
} from "@songmoney/contracts";
import { logger } from "../../logger.js";
import { awardForAcceptedSubmission } from "../progression/service.js";
import type { ProgressionStore } from "../progression/store.js";
import { emitAnalyticsEvent } from "../analytics/emit.js";
import { advanceCampaignGoalsForSubmission, type CampaignGoalHook } from "../campaigns/participation.js";
import {
  rankedRateLimiter,
  rankedRateLimits,
  rateLimitKeys,
  type RankedRateLimits,
  type RateLimiter,
} from "../sessions/rate-limit.js";
import { recompute } from "./recompute.js";
import { disposition, toAccuracyPct } from "./submission.js";
import {
  supabaseScoreStore,
  type CommittedSubmission,
  type ExistingSubmission,
  type ScoreStore,
  type SubmissionSession,
} from "./store.js";

/**
 * The progression award hook (docs/PROGRESSION.md §Hook) — the single production
 * caller of `awardForAcceptedSubmission`. Injectable so a test can supply a fake
 * that needs no DB; defaults to the real, idempotent, server-authoritative award.
 */
export type ProgressionAwardHook = (
  event: ProgressionAwardEvent,
  now?: Date,
  store?: ProgressionStore,
) => Promise<ProgressionAwardResult>;

function fromExisting(sessionId: string, e: ExistingSubmission): SubmissionResult {
  return {
    submission_id: e.id,
    session_id: sessionId,
    outcome: e.flagged ? "flagged" : "accepted",
    score: e.score,
    accuracy: e.accuracy_pct / 100,
    grade: e.grade,
    max_combo: e.max_combo,
    full_combo: e.full_combo,
    perfect_play: e.perfect_play,
    judgment_counts: e.judgment_counts,
    rank: null,
    personal_best: false,
    suspicious_reasons: [],
    created_at: e.created_at,
  };
}

/**
 * Submit the one allowed result for a ranked session (SPEC §16). Idempotent:
 * re-submitting a session returns the already-recorded result rather than
 * double-counting (dedupe is also enforced by the `score_submissions.session_id`
 * UNIQUE constraint at commit).
 *
 * Per-user submission rate limiting (SPEC §16, docs/LEADERBOARDS.md §5) is
 * evaluated for genuinely-new submissions (AFTER dedupe, so an idempotent re-POST
 * never consumes budget) and folded into the disposition as `rate_limited`. Note
 * the deliberate asymmetry with session creation: an over-limit submission is NOT
 * rejected — it is still recorded with the `rate_limited` flag so the recomputed
 * score and the abuse signal are visible to moderators, while the entry stays
 * hidden from rankings. Limits are config (`rate-limit.ts`); the limiter is
 * injectable so the shared store (rootLevelNeed) can be swapped in.
 */
export async function submitScore(
  userId: string,
  req: ScoreSubmission,
  store: ScoreStore = supabaseScoreStore(),
  limiter: RateLimiter = rankedRateLimiter(),
  limits: RankedRateLimits = rankedRateLimits(),
  award: ProgressionAwardHook = awardForAcceptedSubmission,
  advanceCampaigns: CampaignGoalHook = advanceCampaignGoalsForSubmission,
  emit: (input: AnalyticsEventInput, actingUserId: string | null) => Promise<boolean> = emitAnalyticsEvent,
): Promise<SubmissionResult> {
  const session = await store.getSession(req.session_id);
  if (!session) throw AppError.notFound("Session not found");
  if (session.user_id !== userId) throw AppError.forbidden("Not your session");

  // Dedupe: one submission per session (idempotent re-POST).
  const existing = await store.existingSubmission(req.session_id);
  if (existing) return fromExisting(req.session_id, existing);
  if (session.status !== "open") throw AppError.conflict("Session is not open for submission");

  // Authoritative recompute against the published chart bound to the session.
  const chart = await store.loadChart(session.chart_id);
  const result = recompute(chart, session.difficulty, req.input_events);

  // Per-user submission rate limit (only genuinely-new submissions get here, so
  // retries never consume budget). Over-limit submissions are recorded + flagged,
  // not dropped (docs/LEADERBOARDS.md §5), so the recompute + abuse signal stay
  // auditable.
  const rateLimited = !(await limiter.consume(rateLimitKeys.submission(userId), limits.submission)).allowed;
  const d = disposition(result, req.client_reported.score, rateLimited);
  const accuracyPct = toAccuracyPct(result.accuracy);

  const committed = await store.commitSubmission({
    session,
    score: result.score,
    accuracy_pct: accuracyPct,
    grade: result.grade,
    max_combo: result.max_combo,
    full_combo: d.full_combo,
    perfect_play: d.perfect_play,
    judgment_counts: result.judgments,
    flagged: d.outcome === "flagged",
  });

  logger().info("scores.submit", {
    submissionId: committed.submission_id,
    sessionId: req.session_id,
    userId,
    outcome: d.outcome,
    score: result.score,
    flagged: d.outcome === "flagged",
  });

  // Progression award (SPEC §9/§16, docs/PROGRESSION.md §Hook). Fire the award
  // ONLY for an accepted (non-flagged/non-rate-limited) submission, AFTER the
  // competitive write has committed. Ordering is deliberate: the ranked score is
  // already durably committed, so an award failure can NEVER lose or roll back a
  // score — we just omit `progression_award` (the client shows nothing; a retry
  // re-fires the award). The award is idempotent per `submission_id` (the
  // `progression_awards` ledger), so firing it after the write — or re-firing on
  // a crash/retry — awards exactly once and is never double-applied. A flagged or
  // duplicate submission carries no award (the dedupe branch returns early above).
  let progression_award: ProgressionAwardResult | undefined;
  if (d.outcome === "accepted") {
    const ctx = {
      committed,
      session,
      chart,
      result,
      full_combo: d.full_combo,
      perfect_play: d.perfect_play,
    };
    progression_award = await awardAccepted(store, award, ctx);
    // Analytics producers (SPEC §12 / PHASE6 §1) + campaign-goal participation
    // (SPEC §11 / PHASE6 §4), alongside the Phase-5 award hook. All run AFTER the
    // competitive write has committed and NEVER throw, so they can never lose or
    // roll back the score.
    await recordAcceptedEngagement(store, emit, advanceCampaigns, ctx);
  }

  return {
    submission_id: committed.submission_id,
    session_id: req.session_id,
    outcome: d.outcome,
    score: result.score,
    accuracy: result.accuracy,
    grade: result.grade,
    max_combo: result.max_combo,
    full_combo: d.full_combo,
    perfect_play: d.perfect_play,
    judgment_counts: result.judgments,
    rank: d.outcome === "accepted" ? committed.rank : null,
    personal_best: committed.personal_best,
    suspicious_reasons: d.suspicious_reasons,
    created_at: committed.created_at,
    progression_award,
  };
}

/**
 * Build the authoritative `ProgressionAwardEvent` from the SERVER-recomputed
 * result (never a client number, SPEC §16) and fire the award hook once. Never
 * throws: a missing song-artist or an award failure is logged and swallowed so
 * the already-committed score is preserved (the client simply animates no award
 * and the idempotent hook re-fires on the next submit/retry).
 */
async function awardAccepted(
  store: ScoreStore,
  award: ProgressionAwardHook,
  ctx: {
    committed: CommittedSubmission;
    session: SubmissionSession;
    chart: Chart;
    result: ScoreRecomputeResult;
    full_combo: boolean;
    perfect_play: boolean;
  },
): Promise<ProgressionAwardResult | undefined> {
  const { committed, session, chart, result } = ctx;
  try {
    const artistId = await store.loadSongArtist(session.song_id);
    if (!artistId) {
      logger().warn("scores.award.skip", {
        submissionId: committed.submission_id,
        reason: "song artist not found",
      });
      return undefined;
    }
    const event: ProgressionAwardEvent = {
      submission_id: committed.submission_id,
      user_id: session.user_id,
      song_id: session.song_id,
      artist_id: artistId,
      chart_id: session.chart_id,
      difficulty: session.difficulty,
      chart_version: chart.chart_version,
      score: result.score,
      max_score: chart.max_score,
      accuracy: result.accuracy,
      max_combo: result.max_combo,
      grade: result.grade,
      full_combo: ctx.full_combo,
      perfect_play: ctx.perfect_play,
      personal_best: committed.personal_best,
      created_at: committed.created_at,
    };
    return await award(event);
  } catch (err) {
    // An award failure must never fail the submission — the score is already
    // committed. Log and continue; the idempotent hook self-heals on a retry.
    logger().error("scores.award.failed", {
      submissionId: committed.submission_id,
      error: err instanceof Error ? err.message : String(err),
    });
    return undefined;
  }
}

/**
 * Record platform-observed engagement for an ACCEPTED submission (SPEC §12 /
 * PHASE6 §1, §4), alongside the progression award. Emits `play_complete` always,
 * `repeat_play` when the player has a prior accepted play of the song (server
 * detects), and advances any active campaign's goals for the song. NEVER throws:
 * the score is already committed, so a telemetry/campaign failure is logged and
 * swallowed — the client simply sees no campaign/analytics side effect.
 */
async function recordAcceptedEngagement(
  store: ScoreStore,
  emit: (input: AnalyticsEventInput, actingUserId: string | null) => Promise<boolean>,
  advanceCampaigns: CampaignGoalHook,
  ctx: {
    committed: CommittedSubmission;
    session: SubmissionSession;
    chart: Chart;
    result: ScoreRecomputeResult;
    full_combo: boolean;
    perfect_play: boolean;
  },
): Promise<void> {
  const { committed, session, chart, result } = ctx;
  try {
    const artistId = await store.loadSongArtist(session.song_id);
    const base = { song_id: session.song_id, artist_id: artistId, campaign_id: null, props: {} };
    await emit({ kind: "play_complete", ...base }, session.user_id);

    const repeat = store.hasPriorAcceptedPlay
      ? await store.hasPriorAcceptedPlay(session.user_id, session.song_id, committed.submission_id)
      : false;
    if (repeat) await emit({ kind: "repeat_play", ...base }, session.user_id);

    // Campaign-goal participation needs the artist (campaign songs are artist-owned).
    if (artistId) {
      const event: ProgressionAwardEvent = {
        submission_id: committed.submission_id,
        user_id: session.user_id,
        song_id: session.song_id,
        artist_id: artistId,
        chart_id: session.chart_id,
        difficulty: session.difficulty,
        chart_version: chart.chart_version,
        score: result.score,
        max_score: chart.max_score,
        accuracy: result.accuracy,
        max_combo: result.max_combo,
        grade: result.grade,
        full_combo: ctx.full_combo,
        perfect_play: ctx.perfect_play,
        personal_best: committed.personal_best,
        created_at: committed.created_at,
      };
      await advanceCampaigns(event);
    }
  } catch (err) {
    logger().warn("scores.engagement failed (swallowed)", {
      submissionId: committed.submission_id,
      error: err instanceof Error ? err.message : String(err),
    });
  }
}

/**
 * The public shareable result behind a share URL (SPEC §21 Phase 4). Only
 * accepted (non-flagged) submissions of published songs are shareable —
 * flagged/removed results are hidden (SPEC §16).
 */
export async function getShareableResult(
  submissionId: string,
  store: ScoreStore = supabaseScoreStore(),
): Promise<ShareableResult> {
  const row = await store.getShareable(submissionId);
  if (!row || row.flagged) throw AppError.notFound("Result not found");
  return {
    submission_id: row.submission_id,
    song_id: row.song_id,
    song_title: row.song_title,
    artist_name: row.artist_name,
    difficulty: row.difficulty,
    chart_version: row.chart_version,
    user_handle: row.user_handle,
    score: row.score,
    accuracy: row.accuracy_pct / 100,
    grade: row.grade,
    max_combo: row.max_combo,
    full_combo: row.full_combo,
    perfect_play: row.perfect_play,
    rank: null,
    achieved_at: row.achieved_at,
    share_path: `/r/${row.submission_id}`,
  };
}
