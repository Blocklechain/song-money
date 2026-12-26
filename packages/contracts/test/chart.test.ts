import { describe, it, expect } from "vitest";
import {
  Chart,
  LANE_COUNT,
  PROCESSING_STATE_ORDER,
  processingStateProgress,
  type Chart as ChartType,
} from "../src/index.js";

/** A minimal, valid sample chart used to exercise the schema + validity rules. */
function sampleChart(): ChartType {
  return {
    chart_id: "11111111-1111-4111-8111-111111111111",
    song_id: "22222222-2222-4222-8222-222222222222",
    difficulty: "easy",
    algorithm_version: "1.0.0",
    chart_version: 1,
    audio_duration_ms: 10_000,
    offset_ms: 120,
    lanes: LANE_COUNT,
    notes: [
      { t_ms: 500, lane: 0, kind: "tap" },
      { t_ms: 1000, lane: 1, kind: "tap" },
      { t_ms: 1000, lane: 2, kind: "tap" },
      { t_ms: 1500, lane: 3, kind: "tap" },
    ],
    max_score: 1_000_000,
    note_count: 4,
    content_hash: "a".repeat(64),
  };
}

describe("Chart schema", () => {
  it("accepts a well-formed chart", () => {
    const result = Chart.safeParse(sampleChart());
    expect(result.success).toBe(true);
  });

  it("rejects a note past the audio duration", () => {
    const bad = sampleChart();
    bad.notes.push({ t_ms: 20_000, lane: 0, kind: "tap" });
    bad.note_count = bad.notes.length;
    const result = Chart.safeParse(bad);
    expect(result.success).toBe(false);
  });

  it("rejects note_count that disagrees with notes.length", () => {
    const bad = sampleChart();
    bad.note_count = 99;
    const result = Chart.safeParse(bad);
    expect(result.success).toBe(false);
  });

  it("rejects out-of-order notes", () => {
    const bad = sampleChart();
    bad.notes = [
      { t_ms: 1500, lane: 0, kind: "tap" },
      { t_ms: 500, lane: 1, kind: "tap" },
    ];
    bad.note_count = 2;
    const result = Chart.safeParse(bad);
    expect(result.success).toBe(false);
  });

  it("rejects duplicate note at same (t_ms, lane)", () => {
    const bad = sampleChart();
    bad.notes = [
      { t_ms: 500, lane: 0, kind: "tap" },
      { t_ms: 500, lane: 0, kind: "tap" },
    ];
    bad.note_count = 2;
    const result = Chart.safeParse(bad);
    expect(result.success).toBe(false);
  });

  it("rejects a lane outside 0..3", () => {
    const bad = sampleChart();
    bad.notes = [{ t_ms: 500, lane: 7 as 0, kind: "tap" }];
    bad.note_count = 1;
    const result = Chart.safeParse(bad);
    expect(result.success).toBe(false);
  });

  it("rejects a bad content_hash", () => {
    const bad = sampleChart();
    bad.content_hash = "nothex";
    const result = Chart.safeParse(bad);
    expect(result.success).toBe(false);
  });
});

describe("processing state ordering", () => {
  it("has 15 happy-path states ending at published", () => {
    expect(PROCESSING_STATE_ORDER).toHaveLength(15);
    expect(PROCESSING_STATE_ORDER[0]).toBe("upload_initiated");
    expect(PROCESSING_STATE_ORDER[14]).toBe("published");
  });

  it("maps states to 1-based progress and failed to null", () => {
    expect(processingStateProgress("upload_initiated")).toBe(1);
    expect(processingStateProgress("published")).toBe(15);
    expect(processingStateProgress("failed")).toBeNull();
  });
});
