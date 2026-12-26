/**
 * Leaderboard + player-profile orchestration (SPEC §16, §21 Phase 4). Thin:
 * ranking/pagination is pure (`query.ts`), moderation visibility is pure +
 * store-backed (`moderation.ts`), and all IO is behind `LeaderboardStore`.
 */
import { AppError } from "@songmoney/shared";
import type {
  LeaderboardQuery,
  LeaderboardResponse,
  PlayerBestEntry,
  PlayerProfile,
} from "@songmoney/contracts";
import { decodeOffset, rankPage, windowOffsetForUser } from "./query.js";
import { supabaseLeaderboardStore, type LeaderboardStore } from "./store.js";
import { blockedUserIds, hideBlocked } from "../moderation/blocking.js";
import { supabaseModerationStore, type ModerationStore } from "../moderation/store.js";

/** How many rows above the centered user to show in a "near me" window. */
const AROUND_PAD = 5;

/**
 * GET /leaderboards — ranked page for a scope (global / song / difficulty).
 * `viewerId` (optional auth) drives block honoring: a MUTUAL block hides both
 * parties' entries from each other (SPEC §15 social/leaderboard semantics).
 */
export async function getLeaderboard(
  query: LeaderboardQuery,
  viewerId: string | null = null,
  store: LeaderboardStore = supabaseLeaderboardStore(),
  moderationStore: ModerationStore = supabaseModerationStore(),
): Promise<LeaderboardResponse> {
  const allRows = await store.rankableRows(query);
  // Block honoring (SPEC §15): drop entries by anyone in a mutual block relation
  // with the viewer BEFORE ranking, so ranks + total + "near me" are computed
  // over the set the viewer is actually allowed to see.
  const blocked = await blockedUserIds(moderationStore, viewerId, { mutual: true });
  const rows = hideBlocked(allRows, blocked, (r) => r.user_id);

  const offset = query.around_user
    ? windowOffsetForUser(rows, query.around_user, AROUND_PAD)
    : decodeOffset(query.cursor);
  const { entries, nextCursor } = rankPage(rows, offset, query.limit);

  let chartVersion: number | null = null;
  if (query.scope === "difficulty" && query.song_id && query.difficulty) {
    chartVersion = await store.resolveChartVersion(query.song_id, query.difficulty, query.chart_version);
  }

  return {
    scope: query.scope,
    song_id: query.song_id ?? null,
    difficulty: query.difficulty ?? null,
    chart_version: chartVersion,
    entries,
    next_cursor: nextCursor,
    total: rows.length,
  };
}

/** GET /leaderboards/players/:handle — a public player profile. */
export async function getPlayerProfile(
  handle: string,
  viewerId: string | null = null,
  store: LeaderboardStore = supabaseLeaderboardStore(),
  moderationStore: ModerationStore = supabaseModerationStore(),
): Promise<PlayerProfile> {
  const row = await store.profileByHandle(handle);
  if (!row) throw AppError.notFound("Player not found");
  // Block honoring (SPEC §15): a mutual block hides the other party's profile.
  const blocked = await blockedUserIds(moderationStore, viewerId, { mutual: true });
  if (blocked.has(row.user_id)) throw AppError.notFound("Player not found");

  const best_entries: PlayerBestEntry[] = row.best_entries.map((e) => ({
    song_id: e.song_id,
    song_title: e.song_title,
    difficulty: e.difficulty,
    chart_version: e.chart_version,
    score: e.score,
    accuracy: e.accuracy_pct / 100,
    grade: e.grade,
    max_combo: e.max_combo,
    full_combo: e.full_combo,
    perfect_play: e.perfect_play,
    rank: null,
    achieved_at: e.achieved_at,
  }));

  return {
    user_id: row.user_id,
    handle: row.handle,
    joined_at: row.joined_at,
    stats: row.stats,
    best_entries,
  };
}
