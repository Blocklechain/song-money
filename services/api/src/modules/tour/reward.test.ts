/**
 * WORLD TOUR reward-math tests (docs/design/world-tour-meta.md §3). Locks the
 * pure, server-authoritative math: gig payout by grade/difficulty, headliner
 * clear gating, the deterministic roll, and disclosed chest odds.
 */
import { describe, it, expect } from "vitest";
import {
  DEFAULT_CHEST_ODDS,
  DIFFICULTY_MULT,
  ENCORE_BONUS_BY_GRADE,
  GIG_REP_BY_GRADE,
  MAX_ROLL_STEPS,
  gigReward,
  gradeAtLeast,
  hashSeed,
  mulberry32,
  nextPosition,
  rollChest,
  rollSteps,
} from "./reward.js";

describe("gradeAtLeast", () => {
  it("orders D<C<B<A<S", () => {
    expect(gradeAtLeast("S", "B")).toBe(true);
    expect(gradeAtLeast("B", "B")).toBe(true);
    expect(gradeAtLeast("C", "B")).toBe(false);
  });
});

describe("gigReward", () => {
  it("scales base Rep by the difficulty multiplier", () => {
    expect(gigReward("A", "easy", false).rep).toBe(Math.round(GIG_REP_BY_GRADE.A * DIFFICULTY_MULT.easy));
    expect(gigReward("A", "hard", false).rep).toBe(Math.round(GIG_REP_BY_GRADE.A * DIFFICULTY_MULT.hard));
    expect(gigReward("A", "hard", false).rep).toBeGreaterThan(gigReward("A", "easy", false).rep);
  });

  it("grants bonus Encores only from grade B up", () => {
    expect(gigReward("S", "medium", false).encoreBonus).toBe(ENCORE_BONUS_BY_GRADE.S);
    expect(gigReward("D", "medium", false).encoreBonus).toBe(0);
    expect(gigReward("C", "medium", false).encoreBonus).toBe(0);
  });

  it("drops rare/common chests on strong non-headliner gigs, none otherwise", () => {
    expect(gigReward("S", "medium", false).chestTier).toBe("rare");
    expect(gigReward("A", "medium", false).chestTier).toBe("common");
    expect(gigReward("B", "medium", false).chestTier).toBeNull();
    expect(gigReward("D", "medium", false).chestTier).toBeNull();
  });

  it("clears a headliner at B+ and drops a headliner chest; a fail drops nothing", () => {
    const win = gigReward("B", "hard", true);
    expect(win.clearsHeadliner).toBe(true);
    expect(win.chestTier).toBe("headliner");

    const loss = gigReward("C", "hard", true);
    expect(loss.clearsHeadliner).toBe(false);
    expect(loss.chestTier).toBeNull();
  });

  it("never clears a headliner on a non-headliner tile", () => {
    expect(gigReward("S", "hard", false).clearsHeadliner).toBe(false);
  });
});

describe("mulberry32 / hashSeed", () => {
  it("is deterministic for a given seed", () => {
    const a = mulberry32(12345);
    const b = mulberry32(12345);
    expect([a(), a(), a()]).toEqual([b(), b(), b()]);
  });
  it("produces values in [0,1)", () => {
    const r = mulberry32(hashSeed("chest-abc"));
    for (let i = 0; i < 100; i++) {
      const v = r();
      expect(v).toBeGreaterThanOrEqual(0);
      expect(v).toBeLessThan(1);
    }
  });
  it("hashSeed is stable and 32-bit", () => {
    expect(hashSeed("x")).toBe(hashSeed("x"));
    expect(hashSeed("x")).toBeLessThanOrEqual(0xffffffff);
    expect(hashSeed("a")).not.toBe(hashSeed("b"));
  });
});

describe("rollSteps", () => {
  it("stays within 1..MAX_ROLL_STEPS", () => {
    for (let nonce = 0; nonce < 500; nonce++) {
      const s = rollSteps(42, nonce, Math.min(1, nonce / 500));
      expect(s).toBeGreaterThanOrEqual(1);
      expect(s).toBeLessThanOrEqual(MAX_ROLL_STEPS);
    }
  });
  it("is deterministic for (seed, nonce, accuracy)", () => {
    expect(rollSteps(7, 3, 0.9)).toBe(rollSteps(7, 3, 0.9));
  });
  it("rewards on-beat accuracy with more steps on average", () => {
    let low = 0;
    let high = 0;
    for (let n = 0; n < 400; n++) {
      low += rollSteps(99, n, 0.2);
      high += rollSteps(99, n, 0.95);
    }
    expect(high).toBeGreaterThan(low);
  });
});

describe("nextPosition", () => {
  it("loops around the board", () => {
    expect(nextPosition(10, 5, 12)).toBe(3);
    expect(nextPosition(0, 4, 12)).toBe(4);
  });
  it("handles degenerate boards", () => {
    expect(nextPosition(0, 3, 1)).toBe(0);
    expect(nextPosition(0, 3, 0)).toBe(0);
  });
});

describe("rollChest", () => {
  it("always returns an Encore amount from the odds pool", () => {
    const odds = DEFAULT_CHEST_ODDS.rare;
    for (let i = 0; i < 100; i++) {
      const r = rollChest(odds, mulberry32(i));
      expect(odds.encores).toContain(r.encores);
      expect([0, 1]).toContain(r.unlockTokens);
    }
  });
  it("honors the unlock-token percentage (epic grants more often than common)", () => {
    const count = (tier: "common" | "epic") => {
      let n = 0;
      for (let i = 0; i < 2000; i++) {
        n += rollChest(DEFAULT_CHEST_ODDS[tier], mulberry32(i * 2654435761)).unlockTokens;
      }
      return n;
    };
    expect(count("epic")).toBeGreaterThan(count("common"));
  });
  it("is deterministic given the same RNG seed", () => {
    expect(rollChest(DEFAULT_CHEST_ODDS.epic, mulberry32(5))).toEqual(
      rollChest(DEFAULT_CHEST_ODDS.epic, mulberry32(5)),
    );
  });
});
