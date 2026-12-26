/**
 * Leaderboard SERVICE tests (SPEC §23 — leaderboard correctness + moderation
 * permissions) over an in-memory `LeaderboardStore` fake — no DB. The fake
 * builds its rankable rows through the SAME pure visibility/scope functions the
 * Supabase store uses (`toRankableRows` + `inScope`), so these exercise the
 * production filter path end-to-end:
 *   - ranking order + dense ranks across pages (pagination),
 *   - per-song and per-difficulty scoping (+ chart-version echo),
 *   - flagged / removed / suspicious entries hidden,
 *   - only PUBLISHED songs' entries shown.
 */
import { describe, it, expect } from "vitest";
import { LeaderboardQuery } from "@songmoney/contracts";
import type { AppError } from "@songmoney/shared";
import { getLeaderboard, getPlayerProfile } from "./service.js";
import type { LeaderboardStore, ProfileRow } from "./store.js";
import type { ModerationStore } from "../moderation/store.js";
import { decodeOffset } from "./query.js";
import {
  inScope,
  toRankableRows,
  type RankableLookups,
  type RawLeaderboardEntry,
  type SongMeta,
  type SubmissionDetail,
} from "./visibility.js";

const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const SONG_A = uuid(10); // published
const SONG_B = uuid(11); // NOT published

function sub(over: Partial<SubmissionDetail> = {}): SubmissionDetail {
  return {
    accuracy_pct: 90,
    grade: "A",
    max_combo: 50,
    full_combo: false,
    perfect_play: false,
    flagged: false,
    created_at: "2026-02-01T00:00:00.000Z",
    ...over,
  };
}

/**
 * Seed: song A (published) has a hard board (900/800/700/600/500k, the 800k one
 * FLAGGED) and an easy board (650k). Song B (unpublished) has a 950k score that
 * must never surface. One submission per user keeps the ids simple.
 */
interface Seed {
  entries: RawLeaderboardEntry[];
  lookups: RankableLookups;
}

function seed(): Seed {
  const entries: RawLeaderboardEntry[] = [
    { user_id: uuid(1), song_id: SONG_A, difficulty: "hard", best_submission_id: uuid(101), best_score: 900_000 },
    { user_id: uuid(2), song_id: SONG_A, difficulty: "hard", best_submission_id: uuid(102), best_score: 800_000 }, // flagged
    { user_id: uuid(3), song_id: SONG_A, difficulty: "hard", best_submission_id: uuid(103), best_score: 700_000 },
    { user_id: uuid(4), song_id: SONG_A, difficulty: "hard", best_submission_id: uuid(104), best_score: 600_000 },
    { user_id: uuid(5), song_id: SONG_A, difficulty: "hard", best_submission_id: uuid(105), best_score: 500_000 },
    { user_id: uuid(6), song_id: SONG_A, difficulty: "easy", best_submission_id: uuid(106), best_score: 650_000 },
    { user_id: uuid(7), song_id: SONG_B, difficulty: "hard", best_submission_id: uuid(107), best_score: 950_000 }, // unpublished song
  ];
  const lookups: RankableLookups = {
    submissionById: new Map(entries.map((e) => [e.best_submission_id, sub()])),
    handleById: new Map(entries.map((e) => [e.user_id, `p${e.user_id.slice(-1)}`])),
    songById: new Map<string, SongMeta>([
      [SONG_A, { title: "Neon", status: "published" }],
      [SONG_B, { title: "Draft", status: "unpublished" }],
    ]),
  };
  lookups.submissionById.set(uuid(102), sub({ flagged: true }));
  return { entries, lookups };
}

function fakeStore(s: Seed): LeaderboardStore {
  return {
    async resolveChartVersion() {
      return 3; // a fixed "current published version" to assert the echo
    },
    async rankableRows(query) {
      // Mirror the Supabase store: assemble via the shared pure visibility rule,
      // then scope, then order best-score first.
      const rows = toRankableRows(s.entries, s.lookups)
        .filter((r) => inScope(r, query))
        .sort((a, b) => b.score - a.score);
      return rows;
    },
    async profileByHandle(handle) {
      if (handle !== "nova") return null;
      const row: ProfileRow = {
        user_id: uuid(1),
        handle: "nova",
        joined_at: "2026-01-01T00:00:00.000Z",
        stats: {
          total_plays: 3,
          ranked_submissions: 2,
          full_combos: 1,
          perfect_plays: 0,
          best_grade: "S",
          avg_accuracy: 0.93,
          rank_tier: "rhythm",
          level: 4,
          xp: 1200,
          stars: 7,
        },
        best_entries: [
          {
            song_id: SONG_A,
            song_title: "Neon",
            difficulty: "hard",
            chart_version: 3,
            score: 900_000,
            accuracy_pct: 96,
            grade: "S",
            max_combo: 120,
            full_combo: true,
            perfect_play: false,
            achieved_at: "2026-02-01T00:00:00.000Z",
          },
        ],
      };
      return row;
    },
    async moderateSubmission() {
      return { exists: true };
    },
  };
}

const q = (over: Record<string, unknown>) => LeaderboardQuery.parse(over);

/** Mutual-block moderation fake: `relations[viewer]` = ids blocked either way. */
function fakeModeration(relations: Record<string, string[]> = {}): ModerationStore {
  const notUsed = () => {
    throw new Error("not used by the leaderboard block gate");
  };
  return {
    listBlockRelations: async (viewer: string) => relations[viewer] ?? [],
    listBlockedByUser: async (viewer: string) => relations[viewer] ?? [],
    targetExists: notUsed,
    profileExists: notUsed,
    songExists: notUsed,
    findOpenReport: notUsed,
    insertReport: notUsed,
    insertTakedown: notUsed,
    upsertBlock: notUsed,
    deleteBlock: notUsed,
    listBlocks: notUsed,
  } as unknown as ModerationStore;
}

describe("block honoring on leaderboards (SPEC §15 mutual block)", () => {
  it("hides a blocked player's entry + profile from the viewer; revert-to-confirm", async () => {
    const store = fakeStore(seed());
    const viewer = uuid(3);
    const blockedTop = uuid(1); // the 900k leader

    // Before: the 900k leader is present and ranked #1.
    const before = await getLeaderboard(
      q({ scope: "difficulty", song_id: SONG_A, difficulty: "hard", limit: 50 }),
      viewer,
      store,
      fakeModeration(),
    );
    expect(before.entries[0]!.score).toBe(900_000);

    // Viewer is in a mutual block with the leader → their entry disappears and the
    // remaining entries re-rank densely over the visible set.
    const mod = fakeModeration({ [viewer]: [blockedTop] });
    const after = await getLeaderboard(
      q({ scope: "difficulty", song_id: SONG_A, difficulty: "hard", limit: 50 }),
      viewer,
      store,
      mod,
    );
    expect(after.entries.map((e) => e.score)).not.toContain(900_000);
    expect(after.entries[0]!.rank).toBe(1); // dense re-rank over the visible set
    expect(after.entries.map((e) => e.score)).toEqual([700_000, 600_000, 500_000]);

    // The blocked player's public profile 404s for this viewer.
    await expect(getPlayerProfile("nova", viewer, store, mod)).rejects.toMatchObject({
      code: "not_found",
    });

    // Revert-to-confirm: with no block, the leader returns at #1 and the profile resolves.
    const reverted = await getLeaderboard(
      q({ scope: "difficulty", song_id: SONG_A, difficulty: "hard", limit: 50 }),
      viewer,
      store,
      fakeModeration(),
    );
    expect(reverted.entries[0]!.score).toBe(900_000);
    const profile = await getPlayerProfile("nova", viewer, store, fakeModeration());
    expect(profile.handle).toBe("nova");
  });
});

describe("getLeaderboard — global ranking + pagination", () => {
  it("orders by score desc with dense 1-based ranks, hiding flagged + unpublished", async () => {
    const store = fakeStore(seed());
    const res = await getLeaderboard(q({ scope: "global", limit: 2 }), null, store);

    // 7 seeded; the 800k (flagged) and the 950k (unpublished song) are hidden →
    // 5 rankable: 900/700/650/600/500k.
    expect(res.total).toBe(5);
    expect(res.entries.map((e) => e.score)).toEqual([900_000, 700_000]);
    expect(res.entries.map((e) => e.rank)).toEqual([1, 2]);
    expect(res.entries.map((e) => e.user_id)).not.toContain(uuid(2)); // flagged
    expect(res.entries.map((e) => e.user_id)).not.toContain(uuid(7)); // unpublished
    expect(res.next_cursor).not.toBeNull();
  });

  it("continues dense ranking on the next page", async () => {
    const store = fakeStore(seed());
    const p1 = await getLeaderboard(q({ scope: "global", limit: 2 }), null, store);
    const p2 = await getLeaderboard(q({ scope: "global", limit: 2, cursor: p1.next_cursor! }), null, store);
    expect(p2.entries.map((e) => e.rank)).toEqual([3, 4]);
    expect(p2.entries.map((e) => e.score)).toEqual([650_000, 600_000]);
    const p3 = await getLeaderboard(q({ scope: "global", limit: 2, cursor: p2.next_cursor! }), null, store);
    expect(p3.entries.map((e) => e.rank)).toEqual([5]);
    expect(p3.next_cursor).toBeNull();
    // Cursor is an opaque offset that round-trips.
    expect(decodeOffset(p1.next_cursor!)).toBe(2);
  });
});

describe("getLeaderboard — scoping", () => {
  it("per-song returns only that song's entries (both difficulties)", async () => {
    const store = fakeStore(seed());
    const res = await getLeaderboard(q({ scope: "song", song_id: SONG_A, limit: 50 }), null, store);
    expect(res.scope).toBe("song");
    expect(res.song_id).toBe(SONG_A);
    expect(new Set(res.entries.map((e) => e.song_id))).toEqual(new Set([SONG_A]));
    // hard board (900/700/650easy?/600/500) + easy 650k, minus flagged 800k = 5.
    expect(res.entries.map((e) => e.score)).toEqual([900_000, 700_000, 650_000, 600_000, 500_000]);
  });

  it("per-difficulty returns only that (song, difficulty) and echoes the chart version", async () => {
    const store = fakeStore(seed());
    const res = await getLeaderboard(
      q({ scope: "difficulty", song_id: SONG_A, difficulty: "hard", limit: 50 }),
      null,
      store,
    );
    expect(res.scope).toBe("difficulty");
    expect(res.difficulty).toBe("hard");
    expect(res.chart_version).toBe(3); // resolved current published version
    expect(res.entries.every((e) => e.difficulty === "hard")).toBe(true);
    expect(res.entries.map((e) => e.score)).toEqual([900_000, 700_000, 600_000, 500_000]); // easy 650k excluded
  });
});

describe("getLeaderboard — moderation + published-only visibility", () => {
  it("never surfaces a flagged submission on any scope", async () => {
    const store = fakeStore(seed());
    const res = await getLeaderboard(q({ scope: "difficulty", song_id: SONG_A, difficulty: "hard", limit: 50 }), null, store);
    expect(res.entries.map((e) => e.score)).not.toContain(800_000);
  });

  it("never surfaces a score on an unpublished song", async () => {
    const store = fakeStore(seed());
    // Song B is unpublished — a per-song board for it is empty even though it has
    // the catalog's highest raw score.
    const res = await getLeaderboard(q({ scope: "song", song_id: SONG_B, limit: 50 }), null, store);
    expect(res.entries).toHaveLength(0);
    expect(res.total).toBe(0);
  });
});

describe("getPlayerProfile", () => {
  it("maps a profile row to the PlayerProfile shape (accuracy → 0..1)", async () => {
    const store = fakeStore(seed());
    const profile = await getPlayerProfile("nova", null, store);
    expect(profile.handle).toBe("nova");
    expect(profile.stats.ranked_submissions).toBe(2);
    expect(profile.best_entries).toHaveLength(1);
    expect(profile.best_entries[0]!.accuracy).toBeCloseTo(0.96, 10);
    expect(profile.best_entries[0]!.song_id).toBe(SONG_A);
  });

  it("404s an unknown handle", async () => {
    const store = fakeStore(seed());
    await expect(getPlayerProfile("ghost", null, store)).rejects.toMatchObject({ code: "not_found" } as Partial<AppError>);
  });
});
