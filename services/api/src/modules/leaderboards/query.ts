/**
 * PURE leaderboard ranking + pagination (SPEC §16, §20). The store returns
 * visible rows already ordered by score desc; this layer assigns dense 1-based
 * ranks across the full ordered set and pages by an opaque offset cursor. No IO
 * — unit-tested headless (SPEC §23 "leaderboard correctness").
 */
import { AppError } from "@songmoney/shared";
import type { Difficulty, Grade, LeaderboardEntry } from "@songmoney/contracts";

/**
 * A visible best-score row from the store (one per user per scope). Flagged /
 * removed submissions are already excluded by the store (moderation visibility,
 * SPEC §16) — this layer assumes every row is rankable.
 */
export interface RankableRow {
  user_id: string;
  handle: string;
  score: number;
  /** DB percentage form (0..100); converted to 0..1 for the API. */
  accuracy_pct: number;
  grade: Grade;
  max_combo: number;
  full_combo: boolean;
  perfect_play: boolean;
  achieved_at: string;
  song_id: string | null;
  song_title: string | null;
  difficulty: Difficulty | null;
}

// --- Opaque offset cursor (mirror catalog/query.ts) --------------------------

export function encodeOffset(offset: number): string {
  return Buffer.from(`o:${offset}`, "utf8").toString("base64url");
}

export function decodeOffset(cursor: string | undefined): number {
  if (!cursor) return 0;
  let raw: string;
  try {
    raw = Buffer.from(cursor, "base64url").toString("utf8");
  } catch {
    throw AppError.badRequest("Invalid cursor");
  }
  const m = /^o:(\d+)$/.exec(raw);
  if (!m) throw AppError.badRequest("Invalid cursor");
  const n = Number.parseInt(m[1]!, 10);
  if (!Number.isSafeInteger(n) || n < 0) throw AppError.badRequest("Invalid cursor");
  return n;
}

/**
 * Rank the full ordered set and slice one page. Ranks are 1-based and assigned
 * over the WHOLE set (so page 2 continues the numbering), matching how a player
 * reads "you are #124". The input MUST already be sorted best-score first.
 */
export function rankPage(
  rows: RankableRow[],
  offset: number,
  limit: number,
): { entries: LeaderboardEntry[]; nextCursor: string | null } {
  const slice = rows.slice(offset, offset + limit);
  const entries: LeaderboardEntry[] = slice.map((r, i) => ({
    rank: offset + i + 1,
    user_id: r.user_id,
    handle: r.handle,
    score: r.score,
    accuracy: r.accuracy_pct / 100,
    grade: r.grade,
    max_combo: r.max_combo,
    full_combo: r.full_combo,
    perfect_play: r.perfect_play,
    achieved_at: r.achieved_at,
    song_id: r.song_id,
    song_title: r.song_title,
    difficulty: r.difficulty,
  }));
  const nextOffset = offset + slice.length;
  return { entries, nextCursor: nextOffset < rows.length ? encodeOffset(nextOffset) : null };
}

/**
 * Offset that centers a window on a given user (the "players near me" view).
 * Returns the offset so the user sits `pad` rows from the top of the page, or 0
 * when the user is not in the set.
 */
export function windowOffsetForUser(rows: RankableRow[], userId: string, pad: number): number {
  const idx = rows.findIndex((r) => r.user_id === userId);
  if (idx < 0) return 0;
  return Math.max(0, idx - pad);
}
