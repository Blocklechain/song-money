/**
 * CHALLENGE ROTATION + ADVANCE tests (SPEC §9, §23 "campaign scheduling"
 * analogue — challenges rotate on SERVER time). Locks the determinism (same
 * day/week ⇒ same challenge, from a fixed inspectable pool), the UTC window
 * boundaries, and the pure advance/completion rule.
 */
import { describe, it, expect } from "vitest";
import {
  DAILY_POOL,
  WEEKLY_POOL,
  activeChallenges,
  dailyChallenge,
  dailyKey,
  isoWeek,
  weekStart,
  weeklyChallenge,
  weeklyKey,
} from "./rotation.js";
import { advanceChallenge, challengeIncrement } from "./rules.js";
import type { ProgressionAwardEvent } from "@songmoney/contracts";

const AT = new Date("2026-06-03T15:30:00.000Z"); // a Wednesday
const SAME_DAY = new Date("2026-06-03T23:59:59.000Z");
const NEXT_DAY = new Date("2026-06-04T00:00:01.000Z");

function event(over: Partial<ProgressionAwardEvent> = {}): ProgressionAwardEvent {
  return {
    submission_id: "11111111-1111-4111-8111-111111111111",
    user_id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
    song_id: "22222222-2222-4222-8222-222222222222",
    artist_id: "44444444-4444-4444-8444-444444444444",
    chart_id: "33333333-3333-4333-8333-333333333333",
    difficulty: "hard",
    chart_version: 1,
    score: 900,
    max_score: 1000,
    accuracy: 0.97,
    max_combo: 300,
    grade: "A",
    full_combo: true,
    perfect_play: false,
    personal_best: true,
    created_at: AT.toISOString(),
    ...over,
  };
}

describe("rotation determinism (server time)", () => {
  it("picks the same daily challenge for any instant in the same UTC day", () => {
    expect(dailyChallenge(AT).id).toBe(dailyChallenge(SAME_DAY).id);
    expect(dailyChallenge(AT).id).not.toBe(dailyChallenge(NEXT_DAY).id);
  });

  it("picks the same weekly challenge across the whole ISO week and changes next week", () => {
    const nextWeek = new Date("2026-06-10T00:00:00.000Z");
    expect(weeklyChallenge(AT).id).toBe(weeklyChallenge(SAME_DAY).id);
    expect(weeklyChallenge(AT).period_key).not.toBe(weeklyChallenge(nextWeek).period_key);
  });

  it("every chosen challenge comes from its declared pool", () => {
    const { daily, weekly } = activeChallenges(AT);
    expect(DAILY_POOL.some((t) => daily.id.endsWith(t.slug))).toBe(true);
    expect(WEEKLY_POOL.some((t) => weekly.id.endsWith(t.slug))).toBe(true);
  });

  it("period keys + windows are UTC-correct", () => {
    expect(dailyKey(AT)).toBe("2026-06-03");
    const { year, week } = isoWeek(AT);
    expect(year).toBe(2026);
    expect(weeklyKey(AT)).toBe(`2026-W${String(week).padStart(2, "0")}`);
    // ISO week starts Monday: 2026-06-03 is a Wednesday → week start is Mon 2026-06-01.
    expect(weekStart(AT).toISOString()).toBe("2026-06-01T00:00:00.000Z");
    const daily = dailyChallenge(AT);
    expect(daily.starts_at).toBe("2026-06-03T00:00:00.000Z");
    expect(daily.ends_at).toBe("2026-06-04T00:00:00.000Z");
  });
});

describe("challenge advance (pure)", () => {
  const facts = { stars_delta: 2, new_artist: true };

  it("increments by kind", () => {
    expect(challengeIncrement({ kind: "play_songs" } as never, event(), facts)).toBe(1);
    expect(challengeIncrement({ kind: "earn_stars" } as never, event(), facts)).toBe(2);
    expect(challengeIncrement({ kind: "full_combos" } as never, event({ full_combo: true }), facts)).toBe(1);
    expect(challengeIncrement({ kind: "perfect_plays" } as never, event({ perfect_play: false }), facts)).toBe(0);
    expect(challengeIncrement({ kind: "distinct_artists" } as never, event(), facts)).toBe(1);
    expect(challengeIncrement({ kind: "score_total" } as never, event({ score: 900 }), facts)).toBe(900);
  });

  it("accurate_plays respects the min_accuracy param", () => {
    const ch = { kind: "accurate_plays", params: { min_accuracy: 0.95 } } as never;
    expect(challengeIncrement(ch, event({ accuracy: 0.97 }), facts)).toBe(1);
    expect(challengeIncrement(ch, event({ accuracy: 0.9 }), facts)).toBe(0);
  });

  it("clamps at target and flags completion exactly once", () => {
    const ch = {
      id: "d",
      period: "daily",
      kind: "play_songs",
      target: 3,
      reward_xp: 100,
      params: {},
    } as never;
    const first = advanceChallenge(ch, 2, false, event(), facts);
    expect(first).not.toBeNull();
    expect(first!.progress).toBe(3);
    expect(first!.completed).toBe(true);
    expect(first!.reward_xp).toBe(100);

    // Already completed → progress clamps, no second reward.
    const again = advanceChallenge(ch, 3, true, event(), facts);
    expect(again!.completed).toBe(false);
    expect(again!.reward_xp).toBe(0);
  });

  it("returns null for a non-contributing submission (no-op write skip)", () => {
    const ch = { id: "x", period: "daily", kind: "perfect_plays", target: 3, reward_xp: 50, params: {} } as never;
    expect(advanceChallenge(ch, 0, false, event({ perfect_play: false }), facts)).toBeNull();
  });
});
