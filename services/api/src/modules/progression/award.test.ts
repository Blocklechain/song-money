/**
 * PROGRESSION AWARD ENGINE tests (SPEC §9, §23). The pure score→XP→level→rank
 * →stars math the server grants on an accepted ranked submission. Locks the
 * anti-farm replay rule, the difficulty/accuracy/milestone XP shape, level-ups,
 * rank changes, and the best-rating star delta.
 */
import { describe, it, expect } from "vitest";
import type { ProgressionAwardEvent } from "@songmoney/contracts";
import { levelForXp, rankTierForLevel, xpToReachLevel } from "@songmoney/contracts";
import {
  ACCURACY_WEIGHT,
  DIFFICULTY_BASE_XP,
  FIRST_CLEAR_BONUS,
  FULL_COMBO_BONUS,
  PERFECT_PLAY_BONUS,
  applyCoreAward,
  computeXp,
  freshState,
  type AwardContext,
} from "./award.js";

const USER = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const SONG = "22222222-2222-4222-8222-222222222222";
const ARTIST = "44444444-4444-4444-8444-444444444444";
const CHART = "33333333-3333-4333-8333-333333333333";
const NOW = "2026-06-01T00:00:00.000Z";

function event(over: Partial<ProgressionAwardEvent> = {}): ProgressionAwardEvent {
  return {
    submission_id: "11111111-1111-4111-8111-111111111111",
    user_id: USER,
    song_id: SONG,
    artist_id: ARTIST,
    chart_id: CHART,
    difficulty: "hard",
    chart_version: 1,
    score: 1000,
    max_score: 1000,
    accuracy: 1,
    max_combo: 400,
    grade: "S",
    full_combo: true,
    perfect_play: true,
    personal_best: true,
    created_at: NOW,
    ...over,
  };
}

function ctx(over: Partial<AwardContext> = {}): AwardContext {
  return {
    state: freshState(USER, NOW),
    first_clear: true,
    prior_chart_stars: 0,
    first_song: true,
    first_artist: true,
    ...over,
  };
}

describe("computeXp", () => {
  it("awards base + accuracy + full-combo + perfect + first-clear on a perfect hard first clear", () => {
    const xp = computeXp(event(), true);
    const base = DIFFICULTY_BASE_XP.hard; // score==max → full base
    const acc = Math.round(1 * DIFFICULTY_BASE_XP.hard * ACCURACY_WEIGHT);
    expect(xp.multiplier).toBe("full");
    expect(xp.base).toBe(base);
    expect(xp.accuracy_bonus).toBe(acc);
    expect(xp.full_combo_bonus).toBe(FULL_COMBO_BONUS.hard);
    expect(xp.perfect_play_bonus).toBe(PERFECT_PLAY_BONUS.hard);
    expect(xp.first_clear_bonus).toBe(FIRST_CLEAR_BONUS);
    expect(xp.total).toBe(base + acc + FULL_COMBO_BONUS.hard + PERFECT_PLAY_BONUS.hard + FIRST_CLEAR_BONUS);
  });

  it("scales base by the score ratio and difficulty", () => {
    const xp = computeXp(event({ difficulty: "easy", score: 500, max_score: 1000, accuracy: 0.5, full_combo: false, perfect_play: false, grade: "C" }), true);
    expect(xp.base).toBe(Math.round(0.5 * DIFFICULTY_BASE_XP.easy));
    expect(xp.accuracy_bonus).toBe(Math.round(0.5 * DIFFICULTY_BASE_XP.easy * ACCURACY_WEIGHT));
    expect(xp.full_combo_bonus).toBe(0);
    expect(xp.perfect_play_bonus).toBe(0);
  });

  it("DIMINISHES a replay that is neither a first clear nor a personal best (anti-farm)", () => {
    const full = computeXp(event({ full_combo: false, perfect_play: false, grade: "A" }), true);
    const replay = computeXp(event({ full_combo: false, perfect_play: false, grade: "A", personal_best: false }), false);
    expect(replay.multiplier).toBe("replay");
    expect(replay.first_clear_bonus).toBe(0);
    expect(replay.full_combo_bonus).toBe(0);
    expect(replay.total).toBeLessThan(full.total);
    expect(replay.total).toBeGreaterThan(0);
  });

  it("a NEW personal best still earns full XP even when not a first clear", () => {
    const xp = computeXp(event({ personal_best: true }), false);
    expect(xp.multiplier).toBe("full");
    expect(xp.first_clear_bonus).toBe(0); // not a first clear
  });

  it("folds achievement + challenge bonus XP into the total", () => {
    const xp = computeXp(event(), true, { achievement: 200, challenge: 100 });
    expect(xp.achievement_bonus).toBe(200);
    expect(xp.challenge_bonus).toBe(100);
    expect(xp.total).toBe(
      xp.base + xp.accuracy_bonus + xp.full_combo_bonus + xp.perfect_play_bonus + xp.first_clear_bonus + 300,
    );
  });
});

describe("applyCoreAward", () => {
  it("advances xp/level/rank and totals", () => {
    const core = applyCoreAward(event(), ctx());
    expect(core.state.xp).toBe(core.xp.total);
    expect(core.new_level).toBe(levelForXp(core.xp.total));
    expect(core.new_rank).toBe(rankTierForLevel(core.new_level));
    expect(core.state.totals.songs_played).toBe(1);
    expect(core.state.totals.distinct_songs).toBe(1);
    expect(core.state.totals.distinct_artists).toBe(1);
    expect(core.state.totals.full_combos).toBe(1);
    expect(core.state.totals.perfect_plays).toBe(1);
    expect(core.state.totals.s_grades).toBe(1);
    expect(core.state.totals.best_combo).toBe(400);
  });

  it("flags a level-up and a rank change when crossing a threshold", () => {
    // Seed XP one below the level-10 (pulse) threshold so one award crosses it.
    const seed = freshState(USER, NOW);
    seed.xp = xpToReachLevel(10) - 1;
    seed.level = levelForXp(seed.xp);
    seed.rank = rankTierForLevel(seed.level);
    const core = applyCoreAward(event(), ctx({ state: seed }));
    expect(core.leveled_up).toBe(true);
    expect(core.new_level).toBeGreaterThanOrEqual(10);
    expect(core.previous_rank).toBe("rookie");
    expect(core.new_rank).toBe("pulse");
  });

  it("stars: delta is the BEST-rating improvement, capped per chart, never negative", () => {
    // First S play on a fresh chart → 3 stars.
    const first = applyCoreAward(event(), ctx({ prior_chart_stars: 0 }));
    expect(first.chart_stars).toBe(3);
    expect(first.stars_delta).toBe(3);

    // A later worse play on the SAME chart (already 3) → no new stars.
    const worse = applyCoreAward(
      event({ grade: "C", full_combo: false, perfect_play: false, personal_best: false }),
      ctx({ prior_chart_stars: 3, first_clear: false }),
    );
    expect(worse.chart_stars).toBe(3);
    expect(worse.stars_delta).toBe(0);

    // Improving from 1 → 2 stars grants exactly the delta.
    const better = applyCoreAward(
      event({ grade: "A", full_combo: false, perfect_play: false }),
      ctx({ prior_chart_stars: 1 }),
    );
    expect(better.chart_stars).toBe(2);
    expect(better.stars_delta).toBe(1);
  });
});
