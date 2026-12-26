/**
 * Pure visibility/scope tests (SPEC §23 — leaderboard correctness + moderation
 * permissions). Proves a flagged submission and a non-published song are both
 * dropped from rankable rows, a clean published one is kept, and `inScope`
 * filters per-song / per-difficulty.
 */
import { describe, it, expect } from "vitest";
import type { LeaderboardQuery } from "@songmoney/contracts";
import {
  inScope,
  isPublished,
  isRankable,
  toRankableRows,
  type RankableLookups,
  type RawLeaderboardEntry,
  type SongMeta,
  type SubmissionDetail,
} from "./visibility.js";

const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

function sub(over: Partial<SubmissionDetail> = {}): SubmissionDetail {
  return {
    accuracy_pct: 92,
    grade: "A",
    max_combo: 40,
    full_combo: false,
    perfect_play: false,
    flagged: false,
    created_at: "2026-02-01T00:00:00.000Z",
    ...over,
  };
}

function entry(over: Partial<RawLeaderboardEntry> = {}): RawLeaderboardEntry {
  return {
    user_id: uuid(1),
    song_id: uuid(10),
    difficulty: "hard",
    best_submission_id: uuid(100),
    best_score: 900_000,
    ...over,
  };
}

function lookups(over: Partial<RankableLookups> = {}): RankableLookups {
  return {
    submissionById: new Map<string, SubmissionDetail>([[uuid(100), sub()]]),
    handleById: new Map<string, string>([[uuid(1), "nova"]]),
    songById: new Map<string, SongMeta>([[uuid(10), { title: "Neon", status: "published" }]]),
    ...over,
  };
}

describe("isPublished", () => {
  it("is true only for the published status", () => {
    expect(isPublished("published")).toBe(true);
    for (const s of ["processing", "ready", "failed", "unpublished", "removed", "", null, undefined]) {
      expect(isPublished(s)).toBe(false);
    }
  });
});

describe("isRankable", () => {
  it("keeps a clean, published entry", () => {
    expect(isRankable(entry(), lookups())).toBe(true);
  });

  it("drops a flagged / removed / suspicious submission", () => {
    const l = lookups({ submissionById: new Map([[uuid(100), sub({ flagged: true })]]) });
    expect(isRankable(entry(), l)).toBe(false);
  });

  it("drops an entry on a non-published song", () => {
    const l = lookups({ songById: new Map([[uuid(10), { title: "Neon", status: "unpublished" }]]) });
    expect(isRankable(entry(), l)).toBe(false);
  });

  it("drops an entry whose submission or song is missing", () => {
    expect(isRankable(entry(), lookups({ submissionById: new Map() }))).toBe(false);
    expect(isRankable(entry(), lookups({ songById: new Map() }))).toBe(false);
  });
});

describe("toRankableRows", () => {
  it("keeps clean published rows, drops flagged + non-published, preserves order", () => {
    const entries: RawLeaderboardEntry[] = [
      entry({ user_id: uuid(1), best_submission_id: uuid(100), best_score: 900_000 }), // keep
      entry({ user_id: uuid(2), best_submission_id: uuid(200), best_score: 800_000 }), // flagged → drop
      entry({ user_id: uuid(3), song_id: uuid(11), best_submission_id: uuid(300), best_score: 700_000 }), // unpublished → drop
      entry({ user_id: uuid(4), best_submission_id: uuid(400), best_score: 600_000 }), // keep
    ];
    const l: RankableLookups = {
      submissionById: new Map([
        [uuid(100), sub({ created_at: "2026-02-01T00:00:00.000Z" })],
        [uuid(200), sub({ flagged: true })],
        [uuid(300), sub()],
        [uuid(400), sub()],
      ]),
      handleById: new Map([
        [uuid(1), "nova"],
        [uuid(4), "echo"],
      ]),
      songById: new Map([
        [uuid(10), { title: "Neon", status: "published" }],
        [uuid(11), { title: "Hidden", status: "unpublished" }],
      ]),
    };
    const rows = toRankableRows(entries, l);
    expect(rows.map((r) => r.user_id)).toEqual([uuid(1), uuid(4)]);
    expect(rows[0]!.handle).toBe("nova");
    expect(rows[0]!.song_title).toBe("Neon");
    expect(rows[1]!.handle).toBe("echo");
  });

  it("falls back to a placeholder handle when the profile is missing", () => {
    const rows = toRankableRows([entry()], lookups({ handleById: new Map() }));
    expect(rows[0]!.handle).toBe("player");
  });
});

describe("inScope", () => {
  const row = toRankableRows([entry()], lookups())[0]!;
  const q = (over: Partial<LeaderboardQuery>): Pick<LeaderboardQuery, "scope" | "song_id" | "difficulty"> => ({
    scope: "global",
    ...over,
  });

  it("global keeps everything", () => {
    expect(inScope(row, q({ scope: "global" }))).toBe(true);
  });

  it("song scope keeps only the named song", () => {
    expect(inScope(row, q({ scope: "song", song_id: uuid(10) }))).toBe(true);
    expect(inScope(row, q({ scope: "song", song_id: uuid(99) }))).toBe(false);
  });

  it("difficulty scope keeps only the named (song, difficulty)", () => {
    expect(inScope(row, q({ scope: "difficulty", song_id: uuid(10), difficulty: "hard" }))).toBe(true);
    expect(inScope(row, q({ scope: "difficulty", song_id: uuid(10), difficulty: "easy" }))).toBe(false);
  });
});
