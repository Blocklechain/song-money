/**
 * LEADERBOARD + PLAYER-PROFILE read contracts (SPEC §16, §21 Phase 4).
 *
 * Powers both the in-game leaderboards and the public read-only leaderboard
 * website (SPEC §2C). Rankings are keyed off `leaderboard_entries` (best score
 * per user per chart) and are built from ACCEPTED, non-flagged submissions only
 * — flagged/removed entries are hidden (SPEC §16, docs/LEADERBOARDS.md).
 *
 * Additive: composes Uuid/IsoTimestamp, Difficulty and the scores `Grade`;
 * redefines nothing.
 */
import { z } from "zod";
import { IsoTimestamp, Uuid } from "../common.js";
import { Difficulty } from "../chart.js";
import { Grade } from "./scores.js";

/**
 * Leaderboard scope (SPEC §21 Phase 4: global / per-song / per-difficulty).
 *  - `global`     — the top players across all songs/difficulties.
 *  - `song`       — best scores for one song (across its difficulties).
 *  - `difficulty` — best scores for one song at one difficulty (the per-chart
 *                   board most directly comparable, since a chart is one
 *                   `(song, difficulty, version)`).
 */
export const LeaderboardScope = z.enum(["global", "song", "difficulty"]);
export type LeaderboardScope = z.infer<typeof LeaderboardScope>;

/**
 * GET /leaderboards query. `scope` drives which filters are required:
 *  - `song`       → `song_id` required.
 *  - `difficulty` → `song_id` AND `difficulty` required.
 * `chart_version` optionally pins a historic version; omitted ranks the current
 * published version (competitive integrity — comparing like with like, SPEC §16).
 * Parsed from the query string, so numbers are coerced (SPEC §20 pagination).
 */
export const LeaderboardQuery = z
  .object({
    scope: LeaderboardScope.default("global"),
    song_id: Uuid.optional(),
    difficulty: Difficulty.optional(),
    chart_version: z.coerce.number().int().min(1).optional(),
    limit: z.coerce.number().int().min(1).max(100).default(50),
    cursor: z.string().min(1).max(512).optional(),
    /** Center a window of rankings on this user (e.g. "players near me"). */
    around_user: Uuid.optional(),
  })
  .superRefine((q, ctx) => {
    if ((q.scope === "song" || q.scope === "difficulty") && !q.song_id) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["song_id"],
        message: `song_id is required for scope '${q.scope}'`,
      });
    }
    if (q.scope === "difficulty" && !q.difficulty) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["difficulty"],
        message: "difficulty is required for scope 'difficulty'",
      });
    }
  });
export type LeaderboardQuery = z.infer<typeof LeaderboardQuery>;

/**
 * One ranked row. `accuracy` is 0..1 (the canonical scoring scale; the DB stores
 * a percentage and the store converts). `rank` is 1-based and dense within the
 * returned scope.
 */
export const LeaderboardEntry = z.object({
  rank: z.number().int().min(1),
  user_id: Uuid,
  /** Public display handle (username) — never the email (SPEC §12 privacy). */
  handle: z.string(),
  score: z.number().int().min(0),
  accuracy: z.number().min(0).max(1),
  grade: Grade,
  max_combo: z.number().int().min(0),
  full_combo: z.boolean(),
  perfect_play: z.boolean(),
  achieved_at: IsoTimestamp,
  /** Present on global/song scopes so a row can name its song. */
  song_id: Uuid.nullable().default(null),
  song_title: z.string().nullable().default(null),
  difficulty: Difficulty.nullable().default(null),
});
export type LeaderboardEntry = z.infer<typeof LeaderboardEntry>;

/** GET /leaderboards — a page of ranked rows plus the resolved scope echo. */
export const LeaderboardResponse = z.object({
  scope: LeaderboardScope,
  song_id: Uuid.nullable().default(null),
  difficulty: Difficulty.nullable().default(null),
  /** The chart version actually ranked (current published version by default). */
  chart_version: z.number().int().min(1).nullable().default(null),
  entries: z.array(LeaderboardEntry),
  /** Opaque cursor for the next page, or null at the end (SPEC §20). */
  next_cursor: z.string().nullable().default(null),
  /** Total ranked players in scope, when cheaply known; null otherwise. */
  total: z.number().int().min(0).nullable().default(null),
});
export type LeaderboardResponse = z.infer<typeof LeaderboardResponse>;

/** Aggregate player stats for a profile (SPEC §2C player profiles, §9). */
export const PlayerProfileStats = z.object({
  total_plays: z.number().int().min(0),
  ranked_submissions: z.number().int().min(0),
  full_combos: z.number().int().min(0),
  perfect_plays: z.number().int().min(0),
  best_grade: Grade.nullable().default(null),
  avg_accuracy: z.number().min(0).max(1).nullable().default(null),
  /** From `player_progression` (SPEC §9). */
  rank_tier: z.enum([
    "rookie",
    "pulse",
    "rhythm",
    "tempo",
    "resonance",
    "harmonic",
    "virtuoso",
    "legend",
  ]),
  level: z.number().int().min(1),
  xp: z.number().int().min(0),
  stars: z.number().int().min(0),
});
export type PlayerProfileStats = z.infer<typeof PlayerProfileStats>;

/** A player's best result on one chart (for the "best entries" list). */
export const PlayerBestEntry = z.object({
  song_id: Uuid,
  song_title: z.string(),
  difficulty: Difficulty,
  chart_version: z.number().int().min(1),
  score: z.number().int().min(0),
  accuracy: z.number().min(0).max(1),
  grade: Grade,
  max_combo: z.number().int().min(0),
  full_combo: z.boolean(),
  perfect_play: z.boolean(),
  /** Current rank on that chart's board, when known. */
  rank: z.number().int().min(1).nullable().default(null),
  achieved_at: IsoTimestamp,
});
export type PlayerBestEntry = z.infer<typeof PlayerBestEntry>;

/** GET /leaderboards/players/:handle — a public player profile. */
export const PlayerProfile = z.object({
  user_id: Uuid,
  handle: z.string(),
  joined_at: IsoTimestamp.nullable().default(null),
  stats: PlayerProfileStats,
  best_entries: z.array(PlayerBestEntry),
});
export type PlayerProfile = z.infer<typeof PlayerProfile>;

/**
 * Admin leaderboard-moderation action (SPEC §16 "leaderboard moderation").
 *  - `flag`    — mark a submission suspicious → hidden from rankings.
 *  - `unflag`  — clear a false-positive flag → restore visibility.
 *  - `remove`  — moderator removes an entry (cheating confirmed) → hidden.
 *  - `restore` — undo a removal.
 */
export const LeaderboardModerationAction = z.enum(["flag", "unflag", "remove", "restore"]);
export type LeaderboardModerationAction = z.infer<typeof LeaderboardModerationAction>;

/** POST /leaderboards/moderation — hide/flag/restore a leaderboard submission. */
export const LeaderboardModerationRequest = z.object({
  submission_id: Uuid,
  action: LeaderboardModerationAction,
  notes: z.string().max(2000).optional(),
});
export type LeaderboardModerationRequest = z.infer<typeof LeaderboardModerationRequest>;

/** The resulting visibility after an admin moderation action. */
export const LeaderboardModerationResult = z.object({
  submission_id: Uuid,
  action: LeaderboardModerationAction,
  flagged: z.boolean(),
  /** Whether the entry is now shown on rankings. */
  visible: z.boolean(),
  created_at: IsoTimestamp,
});
export type LeaderboardModerationResult = z.infer<typeof LeaderboardModerationResult>;
