/**
 * Canonical server-recompute tests (SPEC §23 "score recomputation",
 * "timing calculations"). These lock the server recompute to docs/SCORING.md and
 * therefore to the Godot `ScoreKeeper`/`Judge`: the hand-computed expected scores
 * below are exactly what the ScoreKeeper model yields for the same judgments.
 */
import { describe, it, expect } from "vitest";
import type { Chart, ChartNote, InputEvent } from "@songmoney/contracts";
import {
  judgeError,
  gradeForAccuracy,
  replay,
  scoreFold,
  recompute,
  detectSuspicious,
  MIN_SAME_LANE_INTERVAL_MS,
} from "./recompute.js";

const HASH = "a".repeat(64);

function chartOf(notes: Array<{ t: number; lane: number }>, durationMs = 60_000): Chart {
  const chartNotes: ChartNote[] = notes.map((n) => ({ t_ms: n.t, lane: n.lane, kind: "tap" as const }));
  return {
    chart_id: "11111111-1111-4111-8111-111111111111",
    song_id: "22222222-2222-4222-8222-222222222222",
    difficulty: "hard",
    algorithm_version: "1.0.0",
    chart_version: 1,
    audio_duration_ms: durationMs,
    offset_ms: 0,
    lanes: 4,
    notes: chartNotes,
    max_score: chartNotes.length > 0 ? 1_000_000 : 0,
    note_count: chartNotes.length,
    content_hash: HASH,
  };
}

const tap = (lane: number, t_ms: number): InputEvent => ({ lane, t_ms });

describe("judgeError — windows (SPEC §4, docs/SCORING.md)", () => {
  it("maps error ms to Perfect/Great/Good and rejects beyond Good", () => {
    expect(judgeError(0)).toBe("perfect");
    expect(judgeError(25)).toBe("perfect");
    expect(judgeError(26)).toBe("great");
    expect(judgeError(55)).toBe("great");
    expect(judgeError(56)).toBe("good");
    expect(judgeError(95)).toBe("good");
    expect(judgeError(96)).toBeNull();
  });
});

describe("gradeForAccuracy — thresholds", () => {
  it("keys grades to final accuracy", () => {
    expect(gradeForAccuracy(1.0)).toBe("S");
    expect(gradeForAccuracy(0.95)).toBe("S");
    expect(gradeForAccuracy(0.9)).toBe("A");
    expect(gradeForAccuracy(0.8)).toBe("B");
    expect(gradeForAccuracy(0.7)).toBe("C");
    expect(gradeForAccuracy(0.699)).toBe("D");
  });
});

describe("recompute — perfect full combo", () => {
  it("earns exactly max_score with grade S", () => {
    const chart = chartOf([
      { t: 1000, lane: 0 },
      { t: 2000, lane: 1 },
      { t: 3000, lane: 2 },
      { t: 4000, lane: 3 },
    ]);
    const taps = [tap(0, 1000), tap(1, 2000), tap(2, 3000), tap(3, 4000)];
    const r = recompute(chart, "hard", taps);
    expect(r.score).toBe(1_000_000);
    expect(r.accuracy).toBe(1);
    expect(r.grade).toBe("S");
    expect(r.max_combo).toBe(4);
    expect(r.combo).toBe(4);
    expect(r.judgments).toEqual({ perfect: 4, great: 0, good: 0, miss: 0 });
    expect(r.suspicious_reasons).toEqual([]);
  });
});

describe("recompute — a broken combo (sum-of-squares penalty)", () => {
  it("matches the hand-computed ScoreKeeper value (3 perfect + 1 miss)", () => {
    // Notes all lane 0 so matching is unambiguous; note at 3000 gets no tap.
    const chart = chartOf([
      { t: 1000, lane: 0 },
      { t: 2000, lane: 0 },
      { t: 3000, lane: 0 },
      { t: 4000, lane: 0 },
    ]);
    const taps = [tap(0, 1000), tap(0, 2000), tap(0, 4000)];
    const r = recompute(chart, "hard", taps);
    // acc_sum=3, N=4 → acc_component .75; runs [2,1] → sum_sq 5, /16 = .3125
    // fraction = .9*.75 + .1*.3125 = .70625 → 706250
    expect(r.score).toBe(706_250);
    expect(r.accuracy).toBe(0.75);
    expect(r.grade).toBe("C");
    expect(r.max_combo).toBe(2);
    expect(r.combo).toBe(1);
    expect(r.judgments).toEqual({ perfect: 3, great: 0, good: 0, miss: 1 });
  });
});

describe("recompute — judgment weights", () => {
  it("a single Great note scores by weight 0.8 (grade B)", () => {
    const chart = chartOf([{ t: 1000, lane: 0 }]);
    const r = recompute(chart, "hard", [tap(0, 1040)]); // err 40 → great
    // acc_component .8, combo_component 1 → .9*.8 + .1*1 = .82 → 820000
    expect(r.score).toBe(820_000);
    expect(r.accuracy).toBeCloseTo(0.8, 10);
    expect(r.grade).toBe("B");
    expect(r.judgments).toEqual({ perfect: 0, great: 1, good: 0, miss: 0 });
  });
});

describe("replay — nearest-note matching mirrors Judge", () => {
  it("consumes the note with the smallest timing error", () => {
    const chart = chartOf([
      { t: 1000, lane: 0 },
      { t: 1040, lane: 0 },
    ]);
    // Tap at 1030: err to 1000 is 30, to 1040 is 10 → the 1040 note (perfect).
    const resolved = replay(chart)([tap(0, 1030)]);
    const hit = resolved.find((x) => x.judgment !== "miss");
    expect(hit?.note_index).toBe(1);
    expect(hit?.judgment).toBe("perfect");
    const missed = resolved.find((x) => x.judgment === "miss");
    expect(missed?.note_index).toBe(0);
  });

  it("orders a late hit after an earlier note's miss by resolution time", () => {
    // note0@1000 missed (resolves 1140), note1@2000 hit late at 2090 (good).
    const chart = chartOf([
      { t: 1000, lane: 0 },
      { t: 2000, lane: 1 },
    ]);
    const resolved = replay(chart)([tap(1, 2090)]);
    expect(resolved.map((x) => x.judgment)).toEqual(["miss", "good"]);
  });
});

describe("recompute — empty taps is an all-miss play", () => {
  it("scores 0 with grade D", () => {
    const chart = chartOf([
      { t: 1000, lane: 0 },
      { t: 2000, lane: 1 },
    ]);
    const r = recompute(chart, "hard", []);
    expect(r.score).toBe(0);
    expect(r.accuracy).toBe(0);
    expect(r.grade).toBe("D");
    expect(r.max_combo).toBe(0);
    expect(r.judgments).toEqual({ perfect: 0, great: 0, good: 0, miss: 2 });
  });
});

describe("recompute — determinism & order independence (SPEC §16)", () => {
  it("is invariant to the order taps are submitted in", () => {
    const chart = chartOf([
      { t: 1000, lane: 0 },
      { t: 2000, lane: 1 },
      { t: 3000, lane: 2 },
    ]);
    const a = recompute(chart, "hard", [tap(0, 1010), tap(1, 1980), tap(2, 3000)]);
    const b = recompute(chart, "hard", [tap(2, 3000), tap(0, 1010), tap(1, 1980)]);
    expect(b).toEqual(a);
  });
});

describe("recompute — defensive binding check", () => {
  it("throws when the chart difficulty does not match the bound difficulty", () => {
    const chart = chartOf([{ t: 1000, lane: 0 }]);
    expect(() => recompute(chart, "easy", [tap(0, 1000)])).toThrow();
  });
});

describe("detectSuspicious — impossible timing & spam (SPEC §16)", () => {
  const base = chartOf([
    { t: 1000, lane: 0 },
    { t: 2000, lane: 1 },
  ]);

  it("flags a tap past the audio end tolerance", () => {
    const reasons = detectSuspicious(base, [tap(0, base.audio_duration_ms + 5000)], {
      perfect: 0,
      great: 0,
      good: 0,
      miss: 2,
    });
    expect(reasons).toContain("input_out_of_bounds");
  });

  it("flags a superhuman same-lane double tap", () => {
    const reasons = detectSuspicious(base, [tap(0, 1000), tap(0, 1000 + MIN_SAME_LANE_INTERVAL_MS - 1)], {
      perfect: 0,
      great: 0,
      good: 0,
      miss: 0,
    });
    expect(reasons).toContain("superhuman_tap_rate");
  });

  it("flags an input flood", () => {
    const flood = Array.from({ length: base.note_count * 4 + 100 }, (_, i) => tap(0, i));
    const reasons = detectSuspicious(base, flood, { perfect: 0, great: 0, good: 0, miss: 2 });
    expect(reasons).toContain("input_flood");
  });

  it("flags more hits than notes (impossible accuracy)", () => {
    const reasons = detectSuspicious(base, [], { perfect: 3, great: 0, good: 0, miss: 0 });
    expect(reasons).toContain("impossible_accuracy");
  });

  it("is clean for a normal play", () => {
    const reasons = detectSuspicious(base, [tap(0, 1000), tap(1, 2000)], {
      perfect: 2,
      great: 0,
      good: 0,
      miss: 0,
    });
    expect(reasons).toEqual([]);
  });
});

describe("scoreFold — exposed for build agents", () => {
  it("is a pure fold over the resolved judgment stream", () => {
    const folded = scoreFold(
      [
        { note_index: 0, judgment: "perfect", resolution_ms: 0 },
        { note_index: 1, judgment: "perfect", resolution_ms: 1 },
      ],
      2,
      1_000_000,
    );
    expect(folded.score).toBe(1_000_000);
    expect(folded.max_combo).toBe(2);
  });
});
