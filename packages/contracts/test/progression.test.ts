/**
 * Phase-5 progression CONTRACT tests (SPEC §9, §23). Locks the pure, shared
 * curve/rank/star helpers that the server award engine and the Godot client
 * both mirror — if these drift, client XP bars and server grants disagree.
 */
import { describe, it, expect } from "vitest";
import {
  MAX_LEVEL,
  RANK_TIERS,
  RANK_TIER_MIN_LEVEL,
  effectiveIntensity,
  levelForXp,
  rankTierForLevel,
  rankTierForXp,
  starRatingFor,
  xpToReachLevel,
} from "../src/index.js";

describe("level curve", () => {
  it("level 1 starts at 0 XP", () => {
    expect(xpToReachLevel(1)).toBe(0);
    expect(levelForXp(0)).toBe(1);
    expect(levelForXp(-50)).toBe(1);
  });

  it("is monotonically increasing per level", () => {
    for (let l = 2; l <= MAX_LEVEL; l++) {
      expect(xpToReachLevel(l)).toBeGreaterThan(xpToReachLevel(l - 1));
    }
  });

  it("levelForXp is the inverse of xpToReachLevel at each threshold", () => {
    for (let l = 1; l <= MAX_LEVEL; l++) {
      const floor = xpToReachLevel(l);
      expect(levelForXp(floor)).toBe(l);
      // One XP below the threshold is still the previous level.
      if (l > 1) expect(levelForXp(floor - 1)).toBe(l - 1);
    }
  });

  it("caps at MAX_LEVEL regardless of XP", () => {
    expect(levelForXp(Number.MAX_SAFE_INTEGER)).toBe(MAX_LEVEL);
    expect(xpToReachLevel(MAX_LEVEL + 50)).toBe(xpToReachLevel(MAX_LEVEL));
  });
});

describe("rank tiers", () => {
  it("has eight tiers in ladder order", () => {
    expect(RANK_TIERS).toEqual([
      "rookie",
      "pulse",
      "rhythm",
      "tempo",
      "resonance",
      "harmonic",
      "virtuoso",
      "legend",
    ]);
  });

  it("level 1 is rookie, top is legend", () => {
    expect(rankTierForLevel(1)).toBe("rookie");
    expect(rankTierForLevel(MAX_LEVEL)).toBe("legend");
  });

  it("each tier begins exactly at its min level and is monotonic", () => {
    for (const tier of RANK_TIERS) {
      const min = RANK_TIER_MIN_LEVEL[tier];
      expect(rankTierForLevel(min)).toBe(tier);
      if (min > 1) {
        // The level just below belongs to a strictly lower tier.
        const below = RANK_TIERS.indexOf(rankTierForLevel(min - 1));
        expect(below).toBeLessThan(RANK_TIERS.indexOf(tier));
      }
    }
  });

  it("rankTierForXp composes level then tier", () => {
    const xp = xpToReachLevel(RANK_TIER_MIN_LEVEL.resonance);
    expect(rankTierForXp(xp)).toBe("resonance");
  });
});

describe("star rating (per chart)", () => {
  it("3 stars for a perfect play or an S grade", () => {
    expect(starRatingFor({ grade: "S", full_combo: false, perfect_play: false })).toBe(3);
    expect(starRatingFor({ grade: "C", full_combo: false, perfect_play: true })).toBe(3);
  });

  it("2 stars for a full combo or an A/B grade", () => {
    expect(starRatingFor({ grade: "A", full_combo: false, perfect_play: false })).toBe(2);
    expect(starRatingFor({ grade: "B", full_combo: false, perfect_play: false })).toBe(2);
    expect(starRatingFor({ grade: "D", full_combo: true, perfect_play: false })).toBe(2);
  });

  it("a plain accepted clear is still worth 1 star (never 0)", () => {
    expect(starRatingFor({ grade: "D", full_combo: false, perfect_play: false })).toBe(1);
    expect(starRatingFor({ grade: "C", full_combo: false, perfect_play: false })).toBe(1);
  });
});

describe("visualizer effective intensity (accessibility clamp)", () => {
  it("clamps the artist choice DOWN to the player ceiling, never up", () => {
    expect(effectiveIntensity("intense", { reduced_effects: false, max_intensity: "subtle" })).toBe(
      "subtle",
    );
    expect(effectiveIntensity("subtle", { reduced_effects: false, max_intensity: "intense" })).toBe(
      "subtle",
    );
  });

  it("reduced_effects forces the lowest preset", () => {
    expect(effectiveIntensity("intense", { reduced_effects: true, max_intensity: "intense" })).toBe(
      "subtle",
    );
  });
});
