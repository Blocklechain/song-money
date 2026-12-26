/**
 * CAMPAIGN-SCOPED leaderboard (SPEC §11 "campaign-specific leaderboards"). This
 * does NOT fork the Phase-4 scoring: it reuses the leaderboards module's own
 * ranking end-to-end. A campaign board is the combined ranking across the
 * campaign's songs — each player's BEST accepted, non-flagged score on any of
 * the campaign's songs — re-ranked with the leaderboards module's PURE
 * `rankPage`/`RankableRow` (imported, never copied).
 *
 * The default seam composes the leaderboards module's public `getLeaderboard`
 * once per campaign song (scope `song`, so moderation visibility + published-song
 * filtering are already applied there). A single-query store seam
 * (`leaderboard_entries WHERE song_id IN (...)`) would be more efficient at large
 * song counts — that is a documented leaderboards-module rootLevelNeed (README).
 */
import type { LeaderboardEntry, LeaderboardResponse } from "@songmoney/contracts";
import { getLeaderboard } from "../leaderboards/service.js";
import { rankPage, type RankableRow } from "../leaderboards/query.js";

/** Rows per song pulled from the reused per-song board before merging. */
const PER_SONG_SCAN = 100;

/**
 * The seam the campaign board ranks over: visible best rows for one song,
 * already moderation-filtered + published-gated by the leaderboards module.
 */
export interface CampaignLeaderboardDeps {
  songBoard(songId: string): Promise<LeaderboardEntry[]>;
}

/** Default seam — reuse the leaderboards module's own song-scoped ranking. */
export function defaultCampaignLeaderboardDeps(): CampaignLeaderboardDeps {
  return {
    async songBoard(songId) {
      const res = await getLeaderboard({
        scope: "song",
        song_id: songId,
        limit: PER_SONG_SCAN,
      } as Parameters<typeof getLeaderboard>[0]);
      return res.entries;
    },
  };
}

/** A leaderboard entry back to a rankable row (accuracy 0..1 → stored pct). */
function toRankable(e: LeaderboardEntry): RankableRow {
  return {
    user_id: e.user_id,
    handle: e.handle,
    score: e.score,
    accuracy_pct: Math.round(e.accuracy * 100 * 100) / 100,
    grade: e.grade,
    max_combo: e.max_combo,
    full_combo: e.full_combo,
    perfect_play: e.perfect_play,
    achieved_at: e.achieved_at,
    song_id: e.song_id,
    song_title: e.song_title,
    difficulty: e.difficulty,
  };
}

/**
 * Build one campaign board page from the campaign's song ids. Pulls each song's
 * reused board, keeps each player's single best score across those songs, orders
 * best-first, and pages with the pure `rankPage`. The response reuses the
 * `LeaderboardResponse` contract with `scope: "global"` (the board spans several
 * songs); each row still names the song its best came from.
 */
export async function buildCampaignLeaderboard(
  songIds: ReadonlyArray<string>,
  offset: number,
  limit: number,
  deps: CampaignLeaderboardDeps = defaultCampaignLeaderboardDeps(),
): Promise<LeaderboardResponse> {
  const best = new Map<string, RankableRow>();
  for (const songId of songIds) {
    const entries = await deps.songBoard(songId);
    for (const entry of entries) {
      const row = toRankable(entry);
      const prev = best.get(row.user_id);
      if (!prev || row.score > prev.score) best.set(row.user_id, row);
    }
  }
  const rows = [...best.values()].sort((a, b) => b.score - a.score);
  const { entries, nextCursor } = rankPage(rows, offset, limit);
  return {
    scope: "global",
    song_id: null,
    difficulty: null,
    chart_version: null,
    entries,
    next_cursor: nextCursor,
    total: rows.length,
  };
}
