/**
 * Pure leaderboard ranking/pagination tests (SPEC §23 "leaderboard correctness").
 */
import { describe, it, expect } from "vitest";
import { rankPage, encodeOffset, decodeOffset, windowOffsetForUser, type RankableRow } from "./query.js";

function row(userId: string, score: number): RankableRow {
  return {
    user_id: userId,
    handle: `p_${userId}`,
    score,
    accuracy_pct: 90,
    grade: "A",
    max_combo: 10,
    full_combo: false,
    perfect_play: false,
    achieved_at: "2026-01-01T00:00:00.000Z",
    song_id: null,
    song_title: null,
    difficulty: null,
  };
}

const rows: RankableRow[] = [row("a", 900), row("b", 800), row("c", 700), row("d", 600), row("e", 500)];

describe("rankPage", () => {
  it("assigns dense 1-based ranks over the whole set", () => {
    const p = rankPage(rows, 0, 2);
    expect(p.entries.map((e) => e.rank)).toEqual([1, 2]);
    expect(p.entries[0]!.user_id).toBe("a");
    expect(p.nextCursor).not.toBeNull();
  });

  it("continues ranking on the next page", () => {
    const offset = decodeOffset(rankPage(rows, 0, 2).nextCursor!);
    const p2 = rankPage(rows, offset, 2);
    expect(p2.entries.map((e) => e.rank)).toEqual([3, 4]);
    expect(p2.entries[0]!.user_id).toBe("c");
  });

  it("returns a null cursor at the end and converts accuracy to 0..1", () => {
    const p = rankPage(rows, 4, 10);
    expect(p.entries).toHaveLength(1);
    expect(p.entries[0]!.rank).toBe(5);
    expect(p.entries[0]!.accuracy).toBeCloseTo(0.9, 10);
    expect(p.nextCursor).toBeNull();
  });
});

describe("offset cursor", () => {
  it("round-trips and rejects garbage", () => {
    expect(decodeOffset(encodeOffset(42))).toBe(42);
    expect(decodeOffset(undefined)).toBe(0);
    expect(() => decodeOffset("!!!not-base64!!!")).toThrow();
  });
});

describe("windowOffsetForUser", () => {
  it("centers the window with padding and clamps at 0", () => {
    expect(windowOffsetForUser(rows, "d", 2)).toBe(1); // index 3 - pad 2
    expect(windowOffsetForUser(rows, "a", 2)).toBe(0); // clamp
    expect(windowOffsetForUser(rows, "zzz", 2)).toBe(0); // not present
  });
});
