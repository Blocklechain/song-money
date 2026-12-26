/**
 * Popularity-indicator tests (SPEC §8). The indicator is bounded and driven by
 * legitimate signals, never raw request counts. Pure — no DB.
 */
import { describe, it, expect } from "vitest";
import { aggregateEngagement, popularityIndicator, trendingScore } from "./popularity.js";

describe("popularityIndicator (SPEC §8)", () => {
  it("is 0 for a brand-new, unplayed song and tagged 'new' once old", () => {
    const old = popularityIndicator({ uniquePlayers: 0, recentPlays: 0, completionRate: 0, ageDays: 400 });
    expect(old.score).toBe(0);
    expect(old.tier).toBe("new");
  });

  it("tags a fresh unplayed song 'rising' on recency", () => {
    const fresh = popularityIndicator({ uniquePlayers: 0, recentPlays: 0, completionRate: 0, ageDays: 2 });
    expect(fresh.tier).toBe("rising");
  });

  it("stays within 0..100", () => {
    const huge = popularityIndicator({ uniquePlayers: 1_000_000, recentPlays: 1_000_000, completionRate: 1, ageDays: 1 });
    expect(huge.score).toBeLessThanOrEqual(100);
    expect(huge.score).toBeGreaterThanOrEqual(0);
  });

  it("rewards more unique players monotonically", () => {
    const a = popularityIndicator({ uniquePlayers: 10, recentPlays: 10, completionRate: 0.5, ageDays: 30 });
    const b = popularityIndicator({ uniquePlayers: 1000, recentPlays: 10, completionRate: 0.5, ageDays: 30 });
    expect(b.score).toBeGreaterThan(a.score);
    expect(b.unique_players).toBe(1000);
  });

  it("escalates the tier with engagement", () => {
    const hot = popularityIndicator({ uniquePlayers: 50_000, recentPlays: 50_000, completionRate: 0.9, ageDays: 10 });
    expect(["popular", "hot"]).toContain(hot.tier);
  });
});

describe("aggregateEngagement (SPEC §8 anti-manipulation)", () => {
  const NOW = new Date("2026-02-01T00:00:00Z").getTime();
  const day = (d: string) => new Date(d).toISOString();

  it("counts DISTINCT players, not raw sessions, and completed plays from submissions", () => {
    const s = "song-1";
    const sessions = [
      { song_id: s, user_id: "u1", started_at: day("2026-01-28") },
      { song_id: s, user_id: "u1", started_at: day("2026-01-29") }, // same player replays
      { song_id: s, user_id: "u2", started_at: day("2026-01-30") },
    ];
    const submissions = [{ song_id: s }, { song_id: s }]; // 2 completed plays
    const stats = aggregateEngagement([s], sessions, submissions, NOW).get(s)!;
    expect(stats.uniquePlayers).toBe(2); // not 3 sessions
    expect(stats.totalPlays).toBe(3);
    expect(stats.completedPlays).toBe(2);
    expect(stats.completionRate).toBeCloseTo(2 / 3, 5);
  });

  it("windows recent plays and ignores rows for other songs", () => {
    const s = "song-1";
    const sessions = [
      { song_id: s, user_id: "u1", started_at: day("2026-01-29") }, // recent
      { song_id: s, user_id: "u2", started_at: day("2025-01-01") }, // old
      { song_id: "other", user_id: "u3", started_at: day("2026-01-29") },
    ];
    const stats = aggregateEngagement([s], sessions, [], NOW).get(s)!;
    expect(stats.recentPlays).toBe(1);
    expect(stats.totalPlays).toBe(2);
  });

  it("returns an empty stat block for a song with no gameplay", () => {
    const stats = aggregateEngagement(["x"], [], [], NOW).get("x")!;
    expect(stats.uniquePlayers).toBe(0);
    expect(stats.completionRate).toBe(0);
  });
});

describe("trendingScore (SPEC §8)", () => {
  it("decays with age for equal engagement", () => {
    const stats = { uniquePlayers: 100, recentPlays: 100, completedPlays: 80, totalPlays: 100, completionRate: 0.8 };
    expect(trendingScore(stats, 1)).toBeGreaterThan(trendingScore(stats, 60));
  });
  it("ranks a fresh unplayed song above an old unplayed one", () => {
    const empty = { uniquePlayers: 0, recentPlays: 0, completedPlays: 0, totalPlays: 0, completionRate: 0 };
    expect(trendingScore(empty, 1)).toBeGreaterThan(trendingScore(empty, 300));
  });
});
