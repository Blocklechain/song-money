/**
 * ACHIEVEMENTS read-service tests (SPEC §9, §23). Locks the catalog + per-player
 * progress VIEW: anonymous callers see everything locked/zeroed, an authenticated
 * caller's unlock state + progress bars come ONLY from the injected store (never
 * from client input — there is no parameter the caller can set to fake an
 * unlock), unlocked achievements pin their bar to the target, and one-shot
 * skill bars stay at 0 until the store says they are unlocked.
 */
import { describe, it, expect } from "vitest";
import type { ProgressionState } from "@songmoney/contracts";
import { ACHIEVEMENTS, ACHIEVEMENTS_BY_CODE } from "./catalog.js";
import { listAchievements } from "./service.js";
import type { AchievementStore } from "./store.js";

const USER = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const NOW = "2026-06-01T00:00:00.000Z";

function state(over: Partial<ProgressionState["totals"]> = {}, extra: Partial<ProgressionState> = {}): ProgressionState {
  return {
    user_id: USER,
    xp: 0,
    level: 1,
    rank: "rookie",
    stars: 0,
    totals: {
      songs_played: 0,
      distinct_songs: 0,
      distinct_artists: 0,
      ranked_submissions: 0,
      full_combos: 0,
      perfect_plays: 0,
      s_grades: 0,
      best_combo: 0,
      ...over,
    },
    updated_at: NOW,
    ...extra,
  };
}

/** A fake store with a fixed unlock set + progression snapshot. */
function fakeStore(unlocked: Map<string, string>, snapshot: ProgressionState | null): AchievementStore {
  return {
    async loadPlayer() {
      return { unlocked, state: snapshot };
    },
  };
}

describe("listAchievements", () => {
  it("returns the full catalog with everything locked + zeroed for an anonymous caller (no store read)", async () => {
    let touched = false;
    const store: AchievementStore = {
      async loadPlayer() {
        touched = true;
        return { unlocked: new Map(), state: null };
      },
    };
    const res = await listAchievements(null, store);
    expect(touched).toBe(false); // anonymous path must never read the store
    expect(res.total_count).toBe(ACHIEVEMENTS.length);
    expect(res.unlocked_count).toBe(0);
    expect(res.catalog.length).toBe(ACHIEVEMENTS.length);
    expect(res.achievements.every((a) => a.unlocked === false)).toBe(true);
    expect(res.achievements.every((a) => a.unlocked_at === null)).toBe(true);
    // No progress bar ever exceeds its target, and count/skill-based bars read 0
    // for a fresh player. Level-based bars show the level-1 baseline (1/target).
    expect(res.achievements.every((a) => a.progress <= a.target)).toBe(true);
    expect(res.achievements.find((a) => a.code === "first_play")!.progress).toBe(0);
    expect(res.achievements.find((a) => a.code === "discover_10_songs")!.progress).toBe(0);
    expect(res.achievements.find((a) => a.code === "level_10")!.progress).toBe(1);
  });

  it("reflects unlock state ONLY from the store (client cannot inject an unlock)", async () => {
    const unlocked = new Map([["first_play", "2026-06-01T12:00:00.000Z"]]);
    const res = await listAchievements(USER, fakeStore(unlocked, state({ songs_played: 1 })));
    const first = res.achievements.find((a) => a.code === "first_play")!;
    expect(first.unlocked).toBe(true);
    expect(first.unlocked_at).toBe("2026-06-01T12:00:00.000Z");
    expect(first.progress).toBe(first.target); // an unlocked bar pins to target
    expect(res.unlocked_count).toBe(1);
    // Everything the store did NOT mark stays locked, regardless of any client wish.
    expect(res.achievements.filter((a) => a.unlocked).map((a) => a.code)).toEqual(["first_play"]);
  });

  it("renders live cumulative/progression progress bars from the snapshot totals", async () => {
    const res = await listAchievements(
      USER,
      fakeStore(new Map(), state({ distinct_songs: 7, songs_played: 7 }, { level: 5, stars: 40 })),
    );
    const discover = res.achievements.find((a) => a.code === "discover_10_songs")!;
    expect(discover.progress).toBe(7); // 7 / 10
    expect(discover.target).toBe(ACHIEVEMENTS_BY_CODE.get("discover_10_songs")!.threshold);
    const level10 = res.achievements.find((a) => a.code === "level_10")!;
    expect(level10.progress).toBe(5); // 5 / 10
    const stars100 = res.achievements.find((a) => a.code === "stars_100")!;
    expect(stars100.progress).toBe(40); // 40 / 100
  });

  it("clamps a progress bar at its target and never exceeds it", async () => {
    const res = await listAchievements(USER, fakeStore(new Map(), state({ distinct_songs: 999 })));
    const discover = res.achievements.find((a) => a.code === "discover_10_songs")!;
    expect(discover.progress).toBe(discover.target);
  });

  it("keeps one-shot skill bars at 0 until the store marks them unlocked", async () => {
    // A player who has landed full combos but holds no one-shot unlock yet: the
    // per-play `first_full_combo` bar reads 0 (it only flips on unlock), while the
    // cumulative `full_combo_10` bar reflects the running total.
    const res = await listAchievements(USER, fakeStore(new Map(), state({ full_combos: 3 })));
    expect(res.achievements.find((a) => a.code === "first_full_combo")!.progress).toBe(0);
    expect(res.achievements.find((a) => a.code === "full_combo_10")!.progress).toBe(3);
  });
});
