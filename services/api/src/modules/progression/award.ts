/**
 * THE PROGRESSION AWARD ENGINE (SPEC §9) — PURE, deterministic, no IO.
 *
 * Given an ACCEPTED ranked submission (the authoritative, server-recomputed
 * `ProgressionAwardEvent`) and a context snapshot of the player's prior state,
 * compute the XP grant, the new level/rank, and the per-chart star delta. This
 * is the single source of the award math; `docs/PROGRESSION.md` is its prose.
 *
 * Invariants (SPEC §9/§16):
 *   - Progression is earned ONLY from gameplay — never purchases (no pay-to-win).
 *   - A flagged submission never reaches here (the scores hook fires only on
 *     accepted results).
 *   - Replays are diminished so a player cannot farm one easy chart: full XP on
 *     a first clear or a NEW personal best; a small `replay` fraction otherwise.
 *   - Stars keep the BEST rating per (song,difficulty); the total only rises.
 */
import type { ProgressionAwardEvent, XpBreakdown } from "@songmoney/contracts";
import {
  levelForXp,
  rankTierForLevel,
  starRatingFor,
  type ProgressionState,
  type RankTier,
  type StarRating,
} from "@songmoney/contracts";

/* -------------------------------------------------------------------------- *
 * XP tuning (SPEC §9; tune HERE, documented in docs/PROGRESSION.md §Award).
 * -------------------------------------------------------------------------- */

/** Difficulty base XP — harder charts reward more skill (SPEC §9). */
export const DIFFICULTY_BASE_XP: Record<"easy" | "medium" | "hard", number> = {
  easy: 100,
  medium: 200,
  hard: 350,
};

/** Accuracy contributes up to this fraction of the difficulty base. */
export const ACCURACY_WEIGHT = 0.5;

/** One-off bonus for a full combo, by difficulty. */
export const FULL_COMBO_BONUS: Record<"easy" | "medium" | "hard", number> = {
  easy: 40,
  medium: 80,
  hard: 140,
};

/** One-off bonus for a perfect play, by difficulty. */
export const PERFECT_PLAY_BONUS: Record<"easy" | "medium" | "hard", number> = {
  easy: 80,
  medium: 160,
  hard: 280,
};

/** Flat bonus the first time a player clears a given (song,difficulty). */
export const FIRST_CLEAR_BONUS = 150;

/** Fraction of base+accuracy XP a non-PB replay earns (anti-farm, SPEC §9). */
export const REPLAY_FACTOR = 0.15;

/** Facts the engine needs beyond the event (resolved from the store). */
export interface AwardContext {
  /** Prior progression snapshot (defaults to a fresh level-1 player). */
  state: ProgressionState;
  /** True when this is the player's FIRST accepted clear of this chart. */
  first_clear: boolean;
  /** The player's BEST star rating on this chart before this submission (0..3). */
  prior_chart_stars: StarRating;
  /** True when the player has never had an accepted clear of this SONG. */
  first_song: boolean;
  /** True when the player has never had an accepted clear from this ARTIST. */
  first_artist: boolean;
}

/** The core (XP + level + rank + stars) award delta, before achievements/challenges. */
export interface CoreAward {
  xp: XpBreakdown;
  previous_level: number;
  new_level: number;
  leveled_up: boolean;
  previous_rank: RankTier;
  new_rank: RankTier;
  stars_delta: number;
  chart_stars: StarRating;
  /** The progression state AFTER the core award (xp/level/rank/stars/totals). */
  state: ProgressionState;
}

/**
 * Compute the XP breakdown for one accepted submission. `bonusXp` is the sum of
 * achievement + challenge reward XP resolved by the service (0 when computing
 * the core grant alone; folded in once known).
 */
export function computeXp(
  event: ProgressionAwardEvent,
  first_clear: boolean,
  bonus: { achievement: number; challenge: number } = { achievement: 0, challenge: 0 },
): XpBreakdown {
  const diff = event.difficulty;
  const base = Math.round((event.score / event.max_score) * DIFFICULTY_BASE_XP[diff]);
  const accuracyBonus = Math.round(event.accuracy * DIFFICULTY_BASE_XP[diff] * ACCURACY_WEIGHT);

  // Full XP for a first clear or a new personal best; diminished for a replay.
  const full = first_clear || event.personal_best;
  if (!full) {
    const replayCore = Math.round((base + accuracyBonus) * REPLAY_FACTOR);
    const total = replayCore + bonus.achievement + bonus.challenge;
    return {
      base: replayCore,
      accuracy_bonus: 0,
      full_combo_bonus: 0,
      perfect_play_bonus: 0,
      first_clear_bonus: 0,
      achievement_bonus: bonus.achievement,
      challenge_bonus: bonus.challenge,
      multiplier: "replay",
      total,
    };
  }

  const fcBonus = event.full_combo ? FULL_COMBO_BONUS[diff] : 0;
  const ppBonus = event.perfect_play ? PERFECT_PLAY_BONUS[diff] : 0;
  const firstClearBonus = first_clear ? FIRST_CLEAR_BONUS : 0;
  const total =
    base + accuracyBonus + fcBonus + ppBonus + firstClearBonus + bonus.achievement + bonus.challenge;
  return {
    base,
    accuracy_bonus: accuracyBonus,
    full_combo_bonus: fcBonus,
    perfect_play_bonus: ppBonus,
    first_clear_bonus: firstClearBonus,
    achievement_bonus: bonus.achievement,
    challenge_bonus: bonus.challenge,
    multiplier: "full",
    total,
  };
}

/**
 * Apply an accepted submission to the player's state, producing the core award.
 * `bonus` folds in achievement/challenge reward XP the service has resolved (so
 * level/rank reflect those too). Totals are advanced from the event + context.
 */
export function applyCoreAward(
  event: ProgressionAwardEvent,
  ctx: AwardContext,
  bonus: { achievement: number; challenge: number } = { achievement: 0, challenge: 0 },
): CoreAward {
  const xp = computeXp(event, ctx.first_clear, bonus);

  const previousLevel = ctx.state.level;
  const previousRank = ctx.state.rank;
  const newXp = ctx.state.xp + xp.total;
  const newLevel = levelForXp(newXp);
  const newRank = rankTierForLevel(newLevel);

  const newRating = starRatingFor({
    grade: event.grade,
    full_combo: event.full_combo,
    perfect_play: event.perfect_play,
  });
  const chartStars = Math.max(ctx.prior_chart_stars, newRating) as StarRating;
  const starsDelta = Math.max(0, chartStars - ctx.prior_chart_stars);

  const t = ctx.state.totals;
  const state: ProgressionState = {
    user_id: event.user_id,
    xp: newXp,
    level: newLevel,
    rank: newRank,
    stars: ctx.state.stars + starsDelta,
    totals: {
      songs_played: t.songs_played + 1,
      distinct_songs: t.distinct_songs + (ctx.first_song ? 1 : 0),
      distinct_artists: t.distinct_artists + (ctx.first_artist ? 1 : 0),
      ranked_submissions: t.ranked_submissions + 1,
      full_combos: t.full_combos + (event.full_combo ? 1 : 0),
      perfect_plays: t.perfect_plays + (event.perfect_play ? 1 : 0),
      s_grades: t.s_grades + (event.grade === "S" ? 1 : 0),
      best_combo: Math.max(t.best_combo, event.max_combo),
    },
    updated_at: event.created_at,
  };

  return {
    xp,
    previous_level: previousLevel,
    new_level: newLevel,
    leveled_up: newLevel > previousLevel,
    previous_rank: previousRank,
    new_rank: newRank,
    stars_delta: starsDelta,
    chart_stars: chartStars,
    state,
  };
}

/** A fresh, zeroed progression state for a player with no prior record. */
export function freshState(userId: string, at: string): ProgressionState {
  return {
    user_id: userId,
    xp: 0,
    level: 1,
    rank: "rookie",
    stars: 0,
    totals: {
      songs_played: 0,
      distinct_songs: 0,
      distinct_artists: 0,
      ranked_submissions: 0,
      full_combos: 0,
      perfect_plays: 0,
      s_grades: 0,
      best_combo: 0,
    },
    updated_at: at,
  };
}
