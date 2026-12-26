import { describe, expect, it } from "vitest";
import {
  formatAccuracy,
  formatDifficulty,
  formatDuration,
  formatRank,
  formatScore,
  medalFor,
} from "./format";

describe("format helpers", () => {
  it("formats scores with separators", () => {
    expect(formatScore(987654)).toBe("987,654");
    expect(formatScore(0)).toBe("0");
    expect(formatScore(-50)).toBe("0");
  });

  it("formats accuracy from 0..1 as a percentage", () => {
    expect(formatAccuracy(0.9512)).toBe("95.12%");
    expect(formatAccuracy(1)).toBe("100.00%");
    expect(formatAccuracy(0)).toBe("0.00%");
    // clamps out-of-range input defensively
    expect(formatAccuracy(1.5)).toBe("100.00%");
  });

  it("formats ordinal ranks, including the 11–13 special case", () => {
    expect(formatRank(1)).toBe("1st");
    expect(formatRank(2)).toBe("2nd");
    expect(formatRank(3)).toBe("3rd");
    expect(formatRank(4)).toBe("4th");
    expect(formatRank(11)).toBe("11th");
    expect(formatRank(12)).toBe("12th");
    expect(formatRank(13)).toBe("13th");
    expect(formatRank(21)).toBe("21st");
    expect(formatRank(112)).toBe("112th");
  });

  it("formats millisecond durations as m:ss", () => {
    expect(formatDuration(215000)).toBe("3:35");
    expect(formatDuration(59000)).toBe("0:59");
    expect(formatDuration(null)).toBe("—");
    expect(formatDuration(-5)).toBe("—");
  });

  it("labels difficulties and podium medals", () => {
    expect(formatDifficulty("easy")).toBe("Easy");
    expect(formatDifficulty("hard")).toBe("Hard");
    expect(medalFor(1)).toBe("🥇");
    expect(medalFor(3)).toBe("🥉");
    expect(medalFor(4)).toBe("");
  });
});
