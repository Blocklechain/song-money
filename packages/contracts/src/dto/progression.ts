/**
 * PROGRESSION / ACHIEVEMENTS / CHALLENGES endpoint DTOs (SPEC §9, Phase 5).
 *
 * Read endpoints are player-facing; writes NEVER happen through these — all
 * XP/level/rank/star/achievement/challenge state is granted server-side by the
 * AWARD HOOK (`ProgressionAwardEvent` → `ProgressionAwardResult`) fired at the
 * point an ACCEPTED ranked submission is recorded (SPEC §9/§16). There is no
 * client "set progression" request by design.
 *
 * Additive: composes the domain models in `../progression.js`, `Uuid`,
 * `IsoTimestamp`, `Difficulty` and the scores `Grade`; redefines nothing.
 */
import { z } from "zod";
import { Grade, IsoTimestamp, Uuid } from "../common.js";
import { Difficulty } from "../chart.js";
import {
  Achievement,
  AchievementProgress,
  AchievementUnlock,
  ChallengeAdvance,
  ChallengeProgress,
  ProgressionState,
  RankTier,
  SongStarRecord,
  StarRating,
} from "../progression.js";

/* ========================================================================== *
 * The award hook (scores module → progression) — SPEC §9/§16
 * ========================================================================== */

/**
 * THE AWARD INPUT. Emitted once per ACCEPTED (non-flagged) ranked submission by
 * the scores subsystem (rootLevelNeed: see docs/PROGRESSION.md §Hook). Carries
 * exactly the authoritative, server-recomputed facts the award engine needs —
 * never any client-reported number. A flagged submission MUST NOT produce an
 * award event (SPEC §16).
 *
 * `max_score` is the chart's maximum possible score (for the score ratio), and
 * `personal_best` echoes whether this submission beat the player's prior best on
 * the chart (the scores RPC already computes it). `submission_id` is the
 * idempotency key: awarding is exactly-once per submission.
 */
export const ProgressionAwardEvent = z.object({
  submission_id: Uuid,
  user_id: Uuid,
  song_id: Uuid,
  artist_id: Uuid,
  chart_id: Uuid,
  difficulty: Difficulty,
  chart_version: z.number().int().min(1),
  score: z.number().int().min(0),
  max_score: z.number().int().min(1),
  accuracy: z.number().min(0).max(1),
  max_combo: z.number().int().min(0),
  grade: Grade,
  full_combo: z.boolean(),
  perfect_play: z.boolean(),
  personal_best: z.boolean(),
  created_at: IsoTimestamp,
});
export type ProgressionAwardEvent = z.infer<typeof ProgressionAwardEvent>;

/** Why a given award granted the XP it did (transparency / telemetry). */
export const XpBreakdown = z.object({
  base: z.number().int().min(0),
  accuracy_bonus: z.number().int().min(0),
  full_combo_bonus: z.number().int().min(0),
  perfect_play_bonus: z.number().int().min(0),
  first_clear_bonus: z.number().int().min(0),
  achievement_bonus: z.number().int().min(0),
  challenge_bonus: z.number().int().min(0),
  /** `full` (first clear / personal best) or `replay` (diminished) — §Award. */
  multiplier: z.enum(["full", "replay"]),
  total: z.number().int().min(0),
});
export type XpBreakdown = z.infer<typeof XpBreakdown>;

/**
 * THE AWARD RESULT. The authoritative progression delta produced by one award,
 * returned to the result screen (SPEC §4 "XP, stars, animated rank progression")
 * and persisted atomically + idempotently (docs/PROGRESSION.md §Hook). Re-firing
 * the same `submission_id` is a no-op that returns `duplicate: true` with the
 * unchanged state.
 */
export const ProgressionAwardResult = z.object({
  submission_id: Uuid,
  /** True when this submission was already awarded (idempotent replay). */
  duplicate: z.boolean().default(false),
  xp_awarded: z.number().int().min(0),
  xp_breakdown: XpBreakdown,
  leveled_up: z.boolean(),
  previous_level: z.number().int().min(1),
  new_level: z.number().int().min(1),
  rank_changed: z.boolean(),
  previous_rank: RankTier,
  new_rank: RankTier,
  /** New stars earned on THIS chart (best-rating improvement only; 0..3). */
  stars_delta: z.number().int().min(0).max(3),
  chart_stars: StarRating,
  /** Progression snapshot AFTER applying the award. */
  state: ProgressionState,
  achievements_unlocked: z.array(AchievementUnlock),
  challenges_advanced: z.array(ChallengeAdvance),
});
export type ProgressionAwardResult = z.infer<typeof ProgressionAwardResult>;

/* ========================================================================== *
 * GET /progression — player progression read
 * ========================================================================== */

/**
 * GET /progression/me (auth) and GET /progression/:handle (public). The public
 * view omits nothing competitive — progression is public (SPEC §2C public
 * profiles) — but is keyed by handle, never email (SPEC §12 privacy).
 */
export const ProgressionResponse = z.object({
  state: ProgressionState,
  /** XP floor of the current level and of the next (for the progress bar). */
  level_xp_floor: z.number().int().min(0),
  next_level_xp: z.number().int().min(0).nullable().default(null),
  /** Convenience: XP into the current level / needed to finish it. */
  xp_into_level: z.number().int().min(0),
  xp_for_level: z.number().int().min(0),
  /** Best star rating per played chart (SPEC §9 per song×difficulty). */
  song_stars: z.array(SongStarRecord).default([]),
});
export type ProgressionResponse = z.infer<typeof ProgressionResponse>;

/* ========================================================================== *
 * GET /achievements — catalog + per-player progress
 * ========================================================================== */

/**
 * GET /achievements. With auth, `achievements` carries the caller's unlock
 * state + progress bars; anonymous callers get the catalog with `unlocked:false`
 * and zeroed progress. `catalog` is always the full definition list (SPEC §9).
 */
export const AchievementsResponse = z.object({
  unlocked_count: z.number().int().min(0),
  total_count: z.number().int().min(0),
  achievements: z.array(AchievementProgress),
  catalog: z.array(Achievement).default([]),
});
export type AchievementsResponse = z.infer<typeof AchievementsResponse>;

/* ========================================================================== *
 * GET /challenges — the current daily + weekly challenges
 * ========================================================================== */

/**
 * GET /challenges. The deterministic daily + weekly challenge(s) for the current
 * server-time window (SPEC §9). With auth, each carries the caller's progress;
 * anonymous callers see the challenges with zeroed progress. `server_time` is
 * echoed so a client can show an accurate countdown without trusting its clock.
 */
export const ChallengesResponse = z.object({
  server_time: IsoTimestamp,
  daily: z.array(ChallengeProgress).default([]),
  weekly: z.array(ChallengeProgress).default([]),
});
export type ChallengesResponse = z.infer<typeof ChallengesResponse>;
