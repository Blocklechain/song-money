/**
 * Phase-6 analytics pure-rule tests (SPEC §12, §23). Deterministic date/aggregate
 * math shared by the async roll-up and the dashboard reads.
 */
import { describe, it, expect } from "vitest";
import type { AnalyticsEventInput } from "@songmoney/contracts";
import {
  bucketDay,
  bucketPeriod,
  canonicalEventKey,
  dedupeEvents,
  difficultyDistribution,
  enumerateDays,
  meanScore,
  scoreDistribution,
  summarizeAggregates,
} from "./rules.js";

function ev(over: Partial<AnalyticsEventInput> = {}): AnalyticsEventInput {
  return {
    kind: "impression",
    song_id: null,
    campaign_id: null,
    artist_id: null,
    props: {},
    ...over,
  };
}

describe("enumerateDays", () => {
  it("is inclusive and ordered", () => {
    expect(enumerateDays("2026-06-01", "2026-06-03")).toEqual([
      "2026-06-01",
      "2026-06-02",
      "2026-06-03",
    ]);
  });
  it("returns [] for an inverted range and caps the span", () => {
    expect(enumerateDays("2026-06-03", "2026-06-01")).toEqual([]);
    expect(enumerateDays("2020-01-01", "2030-01-01").length).toBe(400);
  });
});

describe("bucketPeriod", () => {
  it("day is identity; month is the first; week is the ISO Monday", () => {
    expect(bucketDay("2026-06-15T12:00:00Z")).toBe("2026-06-15");
    expect(bucketPeriod("2026-06-15", "day")).toBe("2026-06-15");
    expect(bucketPeriod("2026-06-15", "month")).toBe("2026-06-01");
    // 2026-06-15 is a Monday → its own ISO-week Monday.
    expect(bucketPeriod("2026-06-17", "week")).toBe("2026-06-15");
  });
});

describe("summarizeAggregates", () => {
  it("sums per metric and derives completion_rate", () => {
    const out = summarizeAggregates([
      { metric: "gameplay_starts", value: 8 },
      { metric: "gameplay_starts", value: 2 },
      { metric: "completed_plays", value: 5 },
      { metric: "unlocks", value: 3 },
    ]);
    expect(out.gameplay_starts).toBe(10);
    expect(out.completed_plays).toBe(5);
    expect(out.unlocks).toBe(3);
    expect(out.completion_rate).toBe(0.5);
  });
  it("omits completion_rate when there are no gameplay starts", () => {
    const out = summarizeAggregates([{ metric: "unlocks", value: 1 }]);
    expect(out.completion_rate).toBeUndefined();
  });
});

describe("dedupeEvents (SPEC §20 — dedupe identical events)", () => {
  const S1 = "11111111-1111-4111-8111-111111111111";
  const S2 = "22222222-2222-4222-8222-222222222222";

  it("collapses byte-identical events, keeping first-seen order", () => {
    const batch = [
      ev({ kind: "impression", song_id: S1 }),
      ev({ kind: "impression", song_id: S1 }), // identical → dropped
      ev({ kind: "impression", song_id: S2 }),
      ev({ kind: "page_view", song_id: S1 }),
    ];
    const out = dedupeEvents(batch);
    expect(out).toHaveLength(3);
    expect(out.map((e) => `${e.kind}:${e.song_id}`)).toEqual([
      "impression:" + S1,
      "impression:" + S2,
      "page_view:" + S1,
    ]);
  });

  it("treats a different subject id or kind as distinct (not deduped)", () => {
    expect(dedupeEvents([ev({ song_id: S1 }), ev({ song_id: S2 })])).toHaveLength(2);
    expect(dedupeEvents([ev({ kind: "impression" }), ev({ kind: "page_view" })])).toHaveLength(2);
  });

  it("is order-insensitive in props but value-sensitive", () => {
    const a = ev({ song_id: S1, props: { surface: "home", slot: 1 } });
    const b = ev({ song_id: S1, props: { slot: 1, surface: "home" } }); // same, reordered
    const c = ev({ song_id: S1, props: { slot: 2, surface: "home" } }); // different value
    expect(canonicalEventKey(a)).toBe(canonicalEventKey(b));
    expect(canonicalEventKey(a)).not.toBe(canonicalEventKey(c));
    expect(dedupeEvents([a, b, c])).toHaveLength(2);
  });
});

describe("difficultyDistribution (SPEC §12)", () => {
  it("counts per tier and always returns all three (zero-filled)", () => {
    expect(difficultyDistribution(["easy", "hard", "hard", "medium", "hard"])).toEqual({
      easy: 1,
      medium: 1,
      hard: 3,
    });
    expect(difficultyDistribution([])).toEqual({ easy: 0, medium: 0, hard: 0 });
  });
});

describe("scoreDistribution + meanScore (SPEC §12)", () => {
  it("buckets scores into the default ordered, gap-free bands", () => {
    const out = scoreDistribution([0, 150_000, 250_000, 999_999, 1_000_000, 1_500_000]);
    expect(out.map((b) => b.count)).toEqual([2, 1, 0, 0, 1, 2]);
    // Bands are ordered and labeled.
    expect(out[0]!.bucket).toBe("0–199,999");
    expect(out[5]!.bucket).toBe("1,000,000+");
  });

  it("clamps a stray negative into the first band and handles empties", () => {
    expect(scoreDistribution([-5])[0]!.count).toBe(1);
    expect(scoreDistribution([]).reduce((n, b) => n + b.count, 0)).toBe(0);
  });

  it("means to a rounded integer, 0 when empty", () => {
    expect(meanScore([100, 200, 301])).toBe(200); // 200.33 → 200
    expect(meanScore([])).toBe(0);
  });
});
