/**
 * Phase-4 contract tests (SPEC §16): ranked sessions, scores, leaderboards.
 * Pure schema checks — no DB, no network.
 */
import { describe, it, expect } from "vitest";
import {
  RankedSessionStart,
  InputEvent,
  ScoreSubmission,
  LeaderboardQuery,
  MAX_INPUT_EVENTS,
} from "../src/index.js";

const UUID = "11111111-1111-4111-8111-111111111111";

describe("RankedSessionStart (SPEC §16 binding)", () => {
  it("accepts a song/difficulty/version triple", () => {
    const r = RankedSessionStart.parse({ song_id: UUID, difficulty: "hard", chart_version: 2 });
    expect(r.chart_version).toBe(2);
  });
  it("rejects a bad difficulty and a zero version", () => {
    expect(RankedSessionStart.safeParse({ song_id: UUID, difficulty: "insane", chart_version: 1 }).success).toBe(false);
    expect(RankedSessionStart.safeParse({ song_id: UUID, difficulty: "easy", chart_version: 0 }).success).toBe(false);
  });
});

describe("InputEvent (compact tap) + ScoreSubmission", () => {
  it("accepts a lane+t_ms tap and a submission", () => {
    expect(InputEvent.parse({ lane: 3, t_ms: 1234 })).toEqual({ lane: 3, t_ms: 1234 });
    const s = ScoreSubmission.parse({
      session_id: UUID,
      input_events: [{ lane: 0, t_ms: 100 }],
      client_reported: { score: 10, accuracy: 0.9, max_combo: 1, grade: "A" },
    });
    expect(s.client_reported.full_combo).toBe(false); // default applied
  });
  it("rejects an out-of-range lane and an over-long event log", () => {
    expect(InputEvent.safeParse({ lane: 4, t_ms: 0 }).success).toBe(false);
    const flood = Array.from({ length: MAX_INPUT_EVENTS + 1 }, () => ({ lane: 0, t_ms: 0 }));
    expect(
      ScoreSubmission.safeParse({
        session_id: UUID,
        input_events: flood,
        client_reported: { score: 0, accuracy: 0, max_combo: 0, grade: "D" },
      }).success,
    ).toBe(false);
  });
});

describe("LeaderboardQuery (SPEC §16 scopes)", () => {
  it("defaults to global with limit 50", () => {
    const q = LeaderboardQuery.parse({});
    expect(q.scope).toBe("global");
    expect(q.limit).toBe(50);
  });
  it("requires song_id for song scope and difficulty for difficulty scope", () => {
    expect(LeaderboardQuery.safeParse({ scope: "song" }).success).toBe(false);
    expect(LeaderboardQuery.safeParse({ scope: "song", song_id: UUID }).success).toBe(true);
    expect(LeaderboardQuery.safeParse({ scope: "difficulty", song_id: UUID }).success).toBe(false);
    expect(LeaderboardQuery.safeParse({ scope: "difficulty", song_id: UUID, difficulty: "medium" }).success).toBe(true);
  });
  it("coerces numeric query params", () => {
    const q = LeaderboardQuery.parse({ scope: "global", limit: "25", chart_version: "3" });
    expect(q.limit).toBe(25);
    expect(q.chart_version).toBe(3);
  });
});
