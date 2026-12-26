/**
 * Pure submission-decision tests (SPEC §23). Flags, score-mismatch tolerance,
 * accepted/flagged disposition, accuracy conversion.
 */
import { describe, it, expect } from "vitest";
import type { ScoreRecomputeResult } from "@songmoney/contracts";
import {
  deriveFlags,
  isScoreMismatch,
  toAccuracyPct,
  decideOutcome,
  mergeSuspicious,
  disposition,
} from "./submission.js";

describe("deriveFlags", () => {
  it("full combo = no misses; perfect play = all perfect", () => {
    expect(deriveFlags({ perfect: 10, great: 0, good: 0, miss: 0 })).toEqual({ full_combo: true, perfect_play: true });
    expect(deriveFlags({ perfect: 5, great: 5, good: 0, miss: 0 })).toEqual({ full_combo: true, perfect_play: false });
    expect(deriveFlags({ perfect: 9, great: 0, good: 0, miss: 1 })).toEqual({ full_combo: false, perfect_play: false });
    expect(deriveFlags({ perfect: 0, great: 0, good: 0, miss: 0 })).toEqual({ full_combo: false, perfect_play: false });
  });
});

describe("isScoreMismatch", () => {
  it("tolerates tiny drift but flags large divergence", () => {
    expect(isScoreMismatch(800_000, 800_000)).toBe(false);
    expect(isScoreMismatch(800_000, 800_500)).toBe(false); // within abs floor
    expect(isScoreMismatch(800_000, 1_000_000)).toBe(true); // 25% over
    expect(isScoreMismatch(100, 100_000)).toBe(true);
  });
});

describe("toAccuracyPct", () => {
  it("converts 0..1 accuracy to a 2dp percentage", () => {
    expect(toAccuracyPct(1)).toBe(100);
    expect(toAccuracyPct(0.75)).toBe(75);
    expect(toAccuracyPct(0.8325)).toBe(83.25);
  });
});

describe("decideOutcome / mergeSuspicious", () => {
  it("accepted iff no suspicious reasons; merges + dedupes", () => {
    expect(decideOutcome([])).toBe("accepted");
    expect(decideOutcome(["score_mismatch"])).toBe("flagged");
    expect(mergeSuspicious(["input_flood"], ["score_mismatch", "input_flood"])).toEqual([
      "input_flood",
      "score_mismatch",
    ]);
  });
});

describe("disposition", () => {
  const clean: ScoreRecomputeResult = {
    score: 900_000,
    accuracy: 0.95,
    combo: 100,
    max_combo: 100,
    grade: "S",
    judgments: { perfect: 90, great: 10, good: 0, miss: 0 },
    suspicious_reasons: [],
  };

  it("accepts a clean, matching play", () => {
    const d = disposition(clean, 900_000, false);
    expect(d.outcome).toBe("accepted");
    expect(d.full_combo).toBe(true);
    expect(d.perfect_play).toBe(false);
    expect(d.suspicious_reasons).toEqual([]);
  });

  it("flags a score mismatch and merges a rate-limit reason", () => {
    const d = disposition(clean, 10, true);
    expect(d.outcome).toBe("flagged");
    expect(d.suspicious_reasons).toContain("score_mismatch");
    expect(d.suspicious_reasons).toContain("rate_limited");
  });

  it("stays flagged when the recompute already found a reason", () => {
    const dirty: ScoreRecomputeResult = { ...clean, suspicious_reasons: ["superhuman_tap_rate"] };
    const d = disposition(dirty, 900_000, false);
    expect(d.outcome).toBe("flagged");
    expect(d.suspicious_reasons).toEqual(["superhuman_tap_rate"]);
  });
});
