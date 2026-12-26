/**
 * PLAYER PROGRESSION domain contracts (SPEC §9, Phase 5). XP, levels, rank
 * tiers, stars, achievements, and daily/weekly challenges.
 *
 * Progression is SERVER-AUTHORITATIVE and awarded ONLY on an ACCEPTED ranked
 * submission (SPEC §9, §16). Nothing here is ever client-set. The level curve,
 * rank thresholds and star rules are pure, deterministic functions exported
 * from this file so the Godot client (XP-to-next-level display, rank badges,
 * star counts) and the server award engine compute byte-identical results from
 * the same constants (SPEC §17 "Godot consumes a mirrored contract"). The
 * canonical prose is docs/PROGRESSION.md.
 *
 * NO pay-to-win: XP/stars/ranks come only from gameplay, never from purchases
 * (SPEC §9/§10). NO gambling/loot boxes: challenges are fixed, deterministic,
 * activity/skill based with cosmetic/noncompetitive rewards.
 *
 * Additive: composes Uuid/IsoTimestamp, Difficulty and the scores `Grade`;
 * redefines nothing. snake_case fields mirror the DB + the GDScript data class.
 */
import { z } from "zod";
import { Grade, IsoTimestamp, Uuid } from "./common.js";
import { Difficulty } from "./chart.js";

/* ========================================================================== *
 * Rank tiers (SPEC §9 ladder)
 * ========================================================================== */

/**
 * The eight competitive rank tiers, lowest → highest (SPEC §9). Mirrors the
 * `player_progression.rank_tier` CHECK and the inline enum in the leaderboards
 * DTO. Ranks are derived from `level` (see `rankTierForLevel`), never set.
 */
export const RankTier = z.enum([
  "rookie",
  "pulse",
  "rhythm",
  "tempo",
  "resonance",
  "harmonic",
  "virtuoso",
  "legend",
]);
export type RankTier = z.infer<typeof RankTier>;

/** The rank tiers in ladder order (index 0 = lowest). */
export const RANK_TIERS: readonly RankTier[] = RankTier.options;

/* ========================================================================== *
 * Level curve + rank thresholds (pure, deterministic — SPEC §9, §17)
 * ========================================================================== */

/**
 * Level curve parameters. Total XP required to REACH level L is
 *   xpToReachLevel(L) = round(LEVEL_XP_BASE * (L - 1) ^ LEVEL_XP_EXPONENT)
 * so level 1 starts at 0 XP and each level costs progressively more. The curve
 * is closed-form invertible (`levelForXp`), so client and server never drift.
 * Levels are capped at `MAX_LEVEL`. Tune here only; everything derives from it.
 */
export const LEVEL_XP_BASE = 500;
export const LEVEL_XP_EXPONENT = 1.5;
export const MAX_LEVEL = 100;

/** Cumulative XP required to reach `level` (level 1 ⇒ 0). */
export function xpToReachLevel(level: number): number {
  const L = Math.max(1, Math.min(MAX_LEVEL, Math.floor(level)));
  if (L <= 1) return 0;
  return Math.round(LEVEL_XP_BASE * Math.pow(L - 1, LEVEL_XP_EXPONENT));
}

/**
 * The level a given total XP corresponds to (1..MAX_LEVEL). Derived directly
 * from `xpToReachLevel` (the source of truth) by a monotonic scan, so it is an
 * EXACT inverse at every threshold — no floating-point boundary drift between
 * the closed-form curve and its inverse (both run on the client and server).
 */
export function levelForXp(xp: number): number {
  const total = Math.max(0, Math.floor(xp));
  if (total <= 0) return 1;
  let level = 1;
  while (level < MAX_LEVEL && total >= xpToReachLevel(level + 1)) level++;
  return level;
}

/**
 * Level thresholds (inclusive lower bound) at which each rank tier begins.
 * Eight tiers spread across 1..MAX_LEVEL. Rank is a pure function of level, so
 * it only ever moves when the level does (SPEC §9 "reward skill + consistency").
 */
export const RANK_TIER_MIN_LEVEL: Readonly<Record<RankTier, number>> = {
  rookie: 1,
  pulse: 10,
  rhythm: 20,
  tempo: 35,
  resonance: 50,
  harmonic: 65,
  virtuoso: 80,
  legend: 95,
};

/** The rank tier for a given level (SPEC §9). */
export function rankTierForLevel(level: number): RankTier {
  const L = Math.max(1, Math.floor(level));
  let tier: RankTier = "rookie";
  for (const t of RANK_TIERS) {
    if (L >= RANK_TIER_MIN_LEVEL[t]) tier = t;
  }
  return tier;
}

/** The rank tier for a given total XP (convenience: level then tier). */
export function rankTierForXp(xp: number): RankTier {
  return rankTierForLevel(levelForXp(xp));
}

/* ========================================================================== *
 * Stars (per song × difficulty — SPEC §9)
 * ========================================================================== */

/** 0..3 star rating earned on a single chart (song × difficulty). */
export const StarRating = z.number().int().min(0).max(3);
export type StarRating = z.infer<typeof StarRating>;

export const MAX_STARS_PER_CHART = 3;

/**
 * The best star rating a result earns on its chart (SPEC §9 "stars"). An
 * ACCEPTED submission is a clear, so the floor is 1. The per-chart record keeps
 * the BEST rating ever earned; the player's total `stars` is the sum of those
 * bests, so stars reward mastery across the catalog and never decrease, and
 * replaying a chart cannot inflate the total (see docs/PROGRESSION.md).
 */
export function starRatingFor(input: {
  grade: Grade;
  full_combo: boolean;
  perfect_play: boolean;
}): StarRating {
  if (input.perfect_play || input.grade === "S") return 3;
  if (input.full_combo || input.grade === "A" || input.grade === "B") return 2;
  return 1;
}

/** A player's best star record on one chart (backs per-chart star display). */
export const SongStarRecord = z.object({
  song_id: Uuid,
  difficulty: Difficulty,
  stars: StarRating,
  updated_at: IsoTimestamp,
});
export type SongStarRecord = z.infer<typeof SongStarRecord>;

/* ========================================================================== *
 * Progression state + totals
 * ========================================================================== */

/**
 * Lifetime gameplay totals that drive achievements/challenges and the public
 * profile (SPEC §9/§12). Derived server-side from accepted submissions; never
 * client-set. Separate from `player_progression` so the award engine can read a
 * cheap cumulative snapshot.
 */
export const ProgressionTotals = z.object({
  songs_played: z.number().int().min(0).default(0),
  distinct_songs: z.number().int().min(0).default(0),
  distinct_artists: z.number().int().min(0).default(0),
  ranked_submissions: z.number().int().min(0).default(0),
  full_combos: z.number().int().min(0).default(0),
  perfect_plays: z.number().int().min(0).default(0),
  s_grades: z.number().int().min(0).default(0),
  best_combo: z.number().int().min(0).default(0),
});
export type ProgressionTotals = z.infer<typeof ProgressionTotals>;

/** The authoritative progression snapshot (mirrors `player_progression`). */
export const ProgressionState = z.object({
  user_id: Uuid,
  xp: z.number().int().min(0),
  level: z.number().int().min(1).max(MAX_LEVEL),
  rank: RankTier,
  stars: z.number().int().min(0),
  totals: ProgressionTotals,
  updated_at: IsoTimestamp,
});
export type ProgressionState = z.infer<typeof ProgressionState>;

/* ========================================================================== *
 * Achievements (SPEC §9)
 * ========================================================================== */

/** Achievement grouping for display (SPEC §9; cosmetic/noncompetitive). */
export const AchievementCategory = z.enum([
  "milestone",
  "skill",
  "discovery",
  "progression",
  "artist",
]);
export type AchievementCategory = z.infer<typeof AchievementCategory>;

/**
 * How an achievement unlocks (SPEC §9). `threshold` on the definition is read
 * against the matching cumulative total/level/star counter; one-shot triggers
 * (e.g. `first_full_combo`) use threshold 1.
 *
 *  - `first_play`            — first accepted ranked clear.
 *  - `full_combo`            — a single full-combo play (one-shot).
 *  - `perfect_play`          — a single perfect play (one-shot).
 *  - `s_grade`               — a single S grade (one-shot).
 *  - `full_combo_count`      — N lifetime full combos.
 *  - `perfect_play_count`    — N lifetime perfect plays.
 *  - `s_grade_count`         — N lifetime S grades.
 *  - `songs_played_count`    — N accepted plays (consistency).
 *  - `distinct_songs_count`  — N distinct songs played (discovery).
 *  - `distinct_artists_count`— N distinct artists played (discovery).
 *  - `star_count`            — N total stars (mastery).
 *  - `level_reached`         — reach level N.
 *  - `max_combo_reached`     — reach a combo of N in one play.
 */
export const AchievementUnlockKind = z.enum([
  "first_play",
  "full_combo",
  "perfect_play",
  "s_grade",
  "full_combo_count",
  "perfect_play_count",
  "s_grade_count",
  "songs_played_count",
  "distinct_songs_count",
  "distinct_artists_count",
  "star_count",
  "level_reached",
  "max_combo_reached",
]);
export type AchievementUnlockKind = z.infer<typeof AchievementUnlockKind>;

/** A catalog achievement definition (mirrors `achievements` + its trigger). */
export const Achievement = z.object({
  code: z.string().min(1).max(64),
  title: z.string(),
  description: z.string(),
  category: AchievementCategory,
  unlock_kind: AchievementUnlockKind,
  /** Count/level/combo threshold the unlock kind is measured against (≥1). */
  threshold: z.number().int().min(1).default(1),
  /** XP granted once when the achievement unlocks (noncompetitive reward). */
  reward_xp: z.number().int().min(0).default(0),
});
export type Achievement = z.infer<typeof Achievement>;

/**
 * A player's progress toward one achievement. `unlocked_at` is set once and
 * never cleared (unlocks are permanent). `progress`/`target` drive a bar.
 */
export const AchievementProgress = z.object({
  code: z.string(),
  title: z.string(),
  description: z.string(),
  category: AchievementCategory,
  unlocked: z.boolean(),
  unlocked_at: IsoTimestamp.nullable().default(null),
  progress: z.number().int().min(0),
  target: z.number().int().min(1),
});
export type AchievementProgress = z.infer<typeof AchievementProgress>;

/** An achievement unlocked by a single award (returned from the award hook). */
export const AchievementUnlock = z.object({
  code: z.string(),
  title: z.string(),
  category: AchievementCategory,
  reward_xp: z.number().int().min(0),
  unlocked_at: IsoTimestamp,
});
export type AchievementUnlock = z.infer<typeof AchievementUnlock>;

/* ========================================================================== *
 * Challenges (daily / weekly — SPEC §9 retention)
 * ========================================================================== */

/** Challenge cadence (SPEC §9: daily featured track + weekly community). */
export const ChallengePeriod = z.enum(["daily", "weekly"]);
export type ChallengePeriod = z.infer<typeof ChallengePeriod>;

/**
 * The measurable objective of a challenge, counted from accepted submissions
 * within the challenge window (SPEC §9). All activity/skill based — never
 * spend-based (no pay-to-win / no gambling).
 *
 *  - `play_songs`        — complete N accepted ranked plays.
 *  - `earn_stars`        — earn N new stars (first-time per-chart star gains).
 *  - `full_combos`       — land N full combos.
 *  - `perfect_plays`     — land N perfect plays.
 *  - `accurate_plays`    — N plays at/above an accuracy target (see `params`).
 *  - `distinct_artists`  — play songs from N distinct artists (discovery).
 *  - `score_total`       — accumulate N total recomputed score.
 */
export const ChallengeKind = z.enum([
  "play_songs",
  "earn_stars",
  "full_combos",
  "perfect_plays",
  "accurate_plays",
  "distinct_artists",
  "score_total",
]);
export type ChallengeKind = z.infer<typeof ChallengeKind>;

/**
 * A scheduled challenge instance. `period_key` is the deterministic server-time
 * bucket (`YYYY-MM-DD` for daily, ISO `YYYY-Www` for weekly) the rotation seeds
 * from, so every client sees the same challenge for the same day/week. Window
 * boundaries are server-authoritative (SPEC §9/§11 "by server time").
 */
export const Challenge = z.object({
  id: z.string().min(1).max(128),
  period: ChallengePeriod,
  period_key: z.string().min(1).max(16),
  kind: ChallengeKind,
  title: z.string(),
  description: z.string(),
  target: z.number().int().min(1),
  /** Kind-specific params, e.g. `{ min_accuracy: 0.9 }` for `accurate_plays`. */
  params: z.record(z.unknown()).default({}),
  reward_xp: z.number().int().min(0).default(0),
  /** Optional cosmetic badge code (noncompetitive, SPEC §9/§11). */
  reward_badge: z.string().max(64).nullable().default(null),
  starts_at: IsoTimestamp,
  ends_at: IsoTimestamp,
});
export type Challenge = z.infer<typeof Challenge>;

/** Visibility status of a challenge for a given player. */
export const ChallengeStatus = z.enum(["active", "completed", "expired"]);
export type ChallengeStatus = z.infer<typeof ChallengeStatus>;

/** A player's progress against one active challenge. */
export const ChallengeProgress = z.object({
  challenge: Challenge,
  status: ChallengeStatus,
  progress: z.number().int().min(0),
  target: z.number().int().min(1),
  completed_at: IsoTimestamp.nullable().default(null),
  reward_claimed: z.boolean().default(false),
});
export type ChallengeProgress = z.infer<typeof ChallengeProgress>;

/** A challenge advanced (and possibly completed) by a single award. */
export const ChallengeAdvance = z.object({
  challenge_id: z.string(),
  period: ChallengePeriod,
  progress: z.number().int().min(0),
  target: z.number().int().min(1),
  completed: z.boolean(),
  reward_xp: z.number().int().min(0).default(0),
});
export type ChallengeAdvance = z.infer<typeof ChallengeAdvance>;
