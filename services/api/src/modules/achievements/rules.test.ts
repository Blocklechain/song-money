/**
 * ACHIEVEMENT UNLOCK RULE tests (SPEC §9, §23). Locks the trigger semantics:
 * one-shot skill unlocks, cumulative-count unlocks against post-award totals,
 * level/star progression unlocks, discovery milestones, "already unlocked" is a
 * no-op, and non-gameplay codes (first_publish) never fire from a play.
 */
import { describe, it, expect } from "vitest";
import type { ProgressionAwardEvent, ProgressionState } from "@songmoney/contracts";
import { evaluateUnlocks } from "./rules.js";

const USER = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const NOW = "2026-06-01T00:00:00.000Z";

function state(over: Partial<ProgressionState["totals"]> = {}, extra: Partial<ProgressionState> = {}): ProgressionState {
  return {
    user_id: USER,
    xp: 0,
    level: 1,
    rank: "rookie",
    stars: 0,
    totals: {
      songs_played: 1,
      distinct_songs: 1,
      distinct_artists: 1,
      ranked_submissions: 1,
      full_combos: 0,
      perfect_plays: 0,
      s_grades: 0,
      best_combo: 0,
      ...over,
    },
    updated_at: NOW,
    ...extra,
  };
}

function event(over: Partial<ProgressionAwardEvent> = {}): ProgressionAwardEvent {
  return {
    submission_id: "11111111-1111-4111-8111-111111111111",
    user_id: USER,
    song_id: "22222222-2222-4222-8222-222222222222",
    artist_id: "44444444-4444-4444-8444-444444444444",
    chart_id: "33333333-3333-4333-8333-333333333333",
    difficulty: "hard",
    chart_version: 1,
    score: 1,
    max_score: 1,
    accuracy: 1,
    max_combo: 0,
    grade: "D",
    full_combo: false,
    perfect_play: false,
    personal_best: true,
    created_at: NOW,
    ...over,
  };
}

const codes = (s: ProgressionState, e: ProgressionAwardEvent, held: string[] = []) =>
  evaluateUnlocks(s, e, new Set(held)).map((u) => u.code);

describe("evaluateUnlocks", () => {
  it("unlocks first_play on the first accepted clear", () => {
    expect(codes(state(), event())).toContain("first_play");
  });

  it("one-shot skill unlocks fire from the single event", () => {
    expect(codes(state({ full_combos: 1 }), event({ full_combo: true }))).toContain("first_full_combo");
    expect(codes(state({ perfect_plays: 1 }), event({ perfect_play: true }))).toContain("first_perfect");
    expect(codes(state({ s_grades: 1 }), event({ grade: "S" }))).toContain("first_s_grade");
  });

  it("cumulative count unlocks fire at the threshold against post-award totals", () => {
    expect(codes(state({ full_combos: 10 }), event({ full_combo: true }))).toContain("full_combo_10");
    expect(codes(state({ perfect_plays: 10 }), event({ perfect_play: true }))).toContain("perfect_10");
    expect(codes(state({ s_grades: 25 }), event({ grade: "S" }))).toContain("s_grade_25");
    expect(codes(state({ songs_played: 100 }), event())).toContain("songs_100");
  });

  it("discovery + progression milestones fire from distinct counts, level and stars", () => {
    expect(codes(state({ distinct_songs: 10 }), event())).toContain("discover_10_songs");
    expect(codes(state({ distinct_artists: 10 }), event())).toContain("discover_10_artists");
    expect(codes(state({}, { level: 10 }), event())).toContain("level_10");
    expect(codes(state({}, { stars: 100 }), event())).toContain("stars_100");
  });

  it("per-play combo milestone fires from the event max_combo", () => {
    expect(codes(state(), event({ max_combo: 500 }))).toContain("combo_500");
    expect(codes(state(), event({ max_combo: 499 }))).not.toContain("combo_500");
  });

  it("does not re-unlock an already-held achievement", () => {
    expect(codes(state(), event(), ["first_play"])).not.toContain("first_play");
  });

  it("never unlocks a non-gameplay achievement (first_publish) from a play", () => {
    expect(codes(state({ songs_played: 999 }), event())).not.toContain("first_publish");
  });
});
