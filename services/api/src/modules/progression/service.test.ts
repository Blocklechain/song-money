/**
 * PROGRESSION SERVICE (award hook) tests (SPEC §9, §16, §23). Exercises the full
 * orchestration against a faithful in-memory `ProgressionStore` fake (no DB):
 *   - idempotent award (re-firing a submission returns the stored result);
 *   - a first accepted clear grants XP, unlocks milestone achievements, and
 *     advances the active challenges;
 *   - completed-challenge + achievement reward XP folds back into the grant and
 *     the persisted state;
 *   - the accepted-only guard rejects a flagged submission.
 */
import { describe, it, expect } from "vitest";
import type {
  Challenge,
  ProgressionAwardEvent,
  ProgressionAwardResult,
  SongStarRecord,
} from "@songmoney/contracts";
import { awardForAcceptedSubmission, getProgression, assertAccepted } from "./service.js";
import { freshState } from "./award.js";
import type {
  AwardContextRow,
  ChallengeStateRow,
  ChallengeUpdate,
  CommitAwardInput,
  ProgressionStore,
} from "./store.js";

const USER = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const SONG = "22222222-2222-4222-8222-222222222222";
const ARTIST = "44444444-4444-4444-8444-444444444444";
const CHART = "33333333-3333-4333-8333-333333333333";
const SUB = "11111111-1111-4111-8111-111111111111";
const NOW = new Date("2026-06-01T12:00:00.000Z");

function event(over: Partial<ProgressionAwardEvent> = {}): ProgressionAwardEvent {
  return {
    submission_id: SUB,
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
    created_at: NOW.toISOString(),
    ...over,
  };
}

function challenge(over: Partial<Challenge> & Pick<Challenge, "id" | "kind" | "target">): Challenge {
  return {
    period: "daily",
    period_key: "2026-06-01",
    title: "t",
    description: "d",
    params: {},
    reward_xp: 100,
    reward_badge: null,
    starts_at: "2026-06-01T00:00:00.000Z",
    ends_at: "2026-06-02T00:00:00.000Z",
    ...over,
  } as Challenge;
}

/** A configurable in-memory store faithful to the award_progression contract. */
class FakeStore implements ProgressionStore {
  committed: CommitAwardInput[] = [];
  priorResult: ProgressionAwardResult | null = null;
  context: AwardContextRow = {
    state: freshState(USER, NOW.toISOString()),
    first_clear: true,
    prior_chart_stars: 0,
    first_song: true,
    first_artist: true,
    already_unlocked: new Set<string>(),
  };
  challengeState: ChallengeStateRow = {
    daily: challenge({ id: "d1", kind: "play_songs", target: 1, reward_xp: 120 }),
    weekly: challenge({ id: "w1", kind: "earn_stars", period: "weekly", target: 30, reward_xp: 500 }),
    progress: {},
    facts: {},
  };

  async awardedResult() {
    return this.priorResult;
  }
  async loadAwardContext() {
    return this.context;
  }
  async loadChallengeState() {
    return this.challengeState;
  }
  async commitAward(input: CommitAwardInput) {
    this.committed.push(input);
    return { created_at: NOW.toISOString() };
  }
  async getProgression() {
    return { state: this.context.state, song_stars: [] as SongStarRecord[] };
  }
}

describe("awardForAcceptedSubmission", () => {
  it("grants XP, unlocks milestone achievements, and advances challenges on a first clear", async () => {
    const store = new FakeStore();
    const res = await awardForAcceptedSubmission(event(), NOW, store);

    expect(res.duplicate).toBe(false);
    expect(res.xp_awarded).toBeGreaterThan(0);
    expect(res.state.xp).toBe(res.xp_awarded);
    expect(res.stars_delta).toBe(3);
    expect(res.chart_stars).toBe(3);

    const codes = res.achievements_unlocked.map((a) => a.code).sort();
    expect(codes).toContain("first_play");
    expect(codes).toContain("first_full_combo");
    expect(codes).toContain("first_perfect");
    expect(codes).toContain("first_s_grade");

    // play_songs daily (target 1) completes; earn_stars weekly (target 30) advances by 3.
    const daily = res.challenges_advanced.find((a) => a.challenge_id === "d1");
    const weekly = res.challenges_advanced.find((a) => a.challenge_id === "w1");
    expect(daily?.completed).toBe(true);
    expect(weekly?.completed).toBe(false);
    expect(weekly?.progress).toBe(3);

    // Reward XP from unlocked achievements + the completed daily folds into the grant.
    expect(res.xp_breakdown.achievement_bonus).toBeGreaterThan(0);
    expect(res.xp_breakdown.challenge_bonus).toBe(120);
    expect(res.xp_awarded).toBe(res.xp_breakdown.total);

    // Persisted exactly once with the precomputed deltas.
    expect(store.committed).toHaveLength(1);
    expect(store.committed[0]!.achievement_codes.sort()).toEqual(codes);
    expect(store.committed[0]!.challenge_updates.find((u: ChallengeUpdate) => u.challenge_id === "d1")?.completed).toBe(
      true,
    );
  });

  it("is idempotent: a re-fired submission returns the stored result and does NOT re-commit", async () => {
    const store = new FakeStore();
    const first = await awardForAcceptedSubmission(event(), NOW, store);
    store.priorResult = first;
    const again = await awardForAcceptedSubmission(event(), NOW, store);
    expect(again.duplicate).toBe(true);
    expect(again.xp_awarded).toBe(first.xp_awarded);
    expect(store.committed).toHaveLength(1); // no second commit
  });

  it("does not re-unlock achievements the player already holds", async () => {
    const store = new FakeStore();
    store.context.already_unlocked = new Set(["first_play", "first_full_combo", "first_perfect", "first_s_grade"]);
    const res = await awardForAcceptedSubmission(event(), NOW, store);
    const codes = res.achievements_unlocked.map((a) => a.code);
    expect(codes).not.toContain("first_play");
    expect(res.xp_breakdown.achievement_bonus).toBe(0);
  });

  it("a diminished replay (no PB, not first clear) grants less and no milestone bonuses", async () => {
    const store = new FakeStore();
    store.context.first_clear = false;
    store.context.prior_chart_stars = 3;
    const res = await awardForAcceptedSubmission(
      event({ personal_best: false, grade: "A", full_combo: false, perfect_play: false }),
      NOW,
      store,
    );
    expect(res.xp_breakdown.multiplier).toBe("replay");
    expect(res.stars_delta).toBe(0);
    expect(res.xp_breakdown.first_clear_bonus).toBe(0);
  });
});

describe("assertAccepted", () => {
  it("rejects a flagged submission (the hook must never award one)", () => {
    expect(() => assertAccepted("flagged")).toThrow();
    expect(() => assertAccepted("accepted")).not.toThrow();
  });
});

describe("getProgression", () => {
  it("returns a zeroed snapshot for a player with no record", async () => {
    const store: ProgressionStore = {
      awardedResult: async () => null,
      loadAwardContext: async () => {
        throw new Error("unused");
      },
      loadChallengeState: async () => {
        throw new Error("unused");
      },
      commitAward: async () => ({ created_at: NOW.toISOString() }),
      getProgression: async () => null,
    };
    const res = await getProgression(USER, store);
    expect(res.state.level).toBe(1);
    expect(res.state.rank).toBe("rookie");
    expect(res.level_xp_floor).toBe(0);
    expect(res.next_level_xp).toBeGreaterThan(0);
  });
});
