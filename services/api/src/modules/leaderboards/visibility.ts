/**
 * PURE leaderboard VISIBILITY + SCOPE rules (SPEC §16 competitive integrity,
 * §8 "only published songs are discoverable"). No IO — unit-tested headless
 * (SPEC §23 "leaderboard correctness" / "moderation permissions").
 *
 * A ranked row is shown on a public board only when BOTH hold:
 *   1. its best submission is NOT flagged — `flag`/`remove`/suspicious-auto-flag
 *      all set `score_submissions.flagged = true`, so flagged, removed AND
 *      suspicious entries vanish from every ranking (SPEC §16 moderation
 *      visibility); and
 *   2. its song is PUBLISHED — an unpublished / removed / still-processing song
 *      must never surface a score publicly (SPEC §8, mirrors the catalog's
 *      published-only rule).
 *
 * The store applies these in code (its default client is service-role and
 * bypasses RLS), and the fake store in the tests applies the SAME functions, so
 * the tested path is the production path.
 */
import type { Difficulty, Grade, LeaderboardQuery } from "@songmoney/contracts";
import type { RankableRow } from "./query.js";

/** A best-per-user entry row as stored on `leaderboard_entries`. */
export interface RawLeaderboardEntry {
  user_id: string;
  song_id: string;
  difficulty: Difficulty;
  best_submission_id: string;
  best_score: number;
}

/** The submission detail a ranked row renders from (`score_submissions`). */
export interface SubmissionDetail {
  /** DB percentage form (0..100). */
  accuracy_pct: number;
  grade: Grade;
  max_combo: number;
  full_combo: boolean;
  perfect_play: boolean;
  /** Moderation + suspicious flag: a true value hides the entry (SPEC §16). */
  flagged: boolean;
  created_at: string;
}

/** The slice of `songs` the visibility rule needs (title for display, status for the gate). */
export interface SongMeta {
  title: string | null;
  status: string;
}

/** Side tables keyed by id for assembling rankable rows. */
export interface RankableLookups {
  submissionById: Map<string, SubmissionDetail>;
  handleById: Map<string, string>;
  songById: Map<string, SongMeta>;
}

/** The ONE published state a score may surface under (SPEC §8). */
export function isPublished(status: string | null | undefined): boolean {
  return status === "published";
}

/**
 * Whether a single best-per-user entry is rankable on a PUBLIC board. Drops a
 * flagged/removed/suspicious submission and a non-published song (SPEC §16, §8).
 */
export function isRankable(entry: RawLeaderboardEntry, lookups: RankableLookups): boolean {
  const detail = lookups.submissionById.get(entry.best_submission_id);
  if (!detail || detail.flagged) return false;
  const song = lookups.songById.get(entry.song_id);
  return isPublished(song?.status);
}

/**
 * Assemble visible, rankable rows from the ordered entries + side tables,
 * dropping flagged submissions and non-published songs. Input order (best score
 * first) is preserved so `query.rankPage` can assign dense ranks directly.
 */
export function toRankableRows(entries: RawLeaderboardEntry[], lookups: RankableLookups): RankableRow[] {
  const rows: RankableRow[] = [];
  for (const e of entries) {
    if (!isRankable(e, lookups)) continue;
    const detail = lookups.submissionById.get(e.best_submission_id)!;
    const song = lookups.songById.get(e.song_id)!;
    rows.push({
      user_id: e.user_id,
      handle: lookups.handleById.get(e.user_id) ?? "player",
      score: Number(e.best_score),
      accuracy_pct: detail.accuracy_pct,
      grade: detail.grade,
      max_combo: detail.max_combo,
      full_combo: detail.full_combo,
      perfect_play: detail.perfect_play,
      achieved_at: detail.created_at,
      song_id: e.song_id,
      song_title: song.title,
      difficulty: e.difficulty,
    });
  }
  return rows;
}

/**
 * Scope predicate (defense-in-depth; the store also scopes at the DB with
 * indexed `.eq` filters on `(song_id, difficulty)`). `global` keeps every row;
 * `song` keeps one song; `difficulty` keeps one `(song, difficulty)` board.
 */
export function inScope(row: RankableRow, query: Pick<LeaderboardQuery, "scope" | "song_id" | "difficulty">): boolean {
  if (query.scope === "song") return row.song_id === query.song_id;
  if (query.scope === "difficulty") return row.song_id === query.song_id && row.difficulty === query.difficulty;
  return true;
}
