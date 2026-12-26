/**
 * WORLD TOUR reward math (docs/design/world-tour-meta.md §3.3, §3.5).
 *
 * Pure, deterministic, dependency-free — the authoritative server-side math the
 * board RPCs (0011) only PERSIST. Nothing here reads a clock or global RNG, so
 * every function is unit-testable and reproducible. Decisions locked 2026-12-26:
 *   * Gig win → Rep + bonus Encores + (sometimes) a chest; XP is granted SEPARATELY
 *     by the progression award hook (0008), never here, so a gig is never
 *     double-counted.
 *   * Chest odds are disclosed and rolled with a SERVER seed (never the client's).
 *   * The "roll" is a skill beat-tap: on-beat accuracy adds steps within a luck band.
 */

export type Grade = "D" | "C" | "B" | "A" | "S";
export type Difficulty = "easy" | "medium" | "hard";
export type ChestTier = "common" | "rare" | "epic" | "headliner";

/** Grades best-last; used for "at least" comparisons. Matches score_submissions. */
const GRADE_ORDER: readonly Grade[] = ["D", "C", "B", "A", "S"] as const;

export function gradeAtLeast(grade: Grade, min: Grade): boolean {
  return GRADE_ORDER.indexOf(grade) >= GRADE_ORDER.indexOf(min);
}

// --- Gig payout ------------------------------------------------------------

/** Base Rep per grade, before the difficulty multiplier. */
export const GIG_REP_BY_GRADE: Record<Grade, number> = { D: 6, C: 12, B: 20, A: 32, S: 48 };
/** Harder charts pay more Rep (reward skill, per pillar 2). */
export const DIFFICULTY_MULT: Record<Difficulty, number> = { easy: 1.0, medium: 1.25, hard: 1.6 };
/** Bonus Encores — skill partially offsets the energy wall (light-touch, §3.1). */
export const ENCORE_BONUS_BY_GRADE: Record<Grade, number> = { D: 0, C: 0, B: 1, A: 2, S: 3 };
/** A headliner (boss) gig is cleared at grade B or better. */
export const HEADLINER_CLEAR_GRADE: Grade = "B";

// Async PvP-lite: a gig's contribution to a co-op community meter, by the
// SERVER-verified grade (never a client-supplied amount). Keeps the shared
// meter un-spoofable — one accepted gig, grade-weighted points.
export const COOP_POINTS_BY_GRADE: Record<Grade, number> = { D: 1, C: 2, B: 3, A: 5, S: 8 };

export interface GigReward {
  /** Rep added to the board milestone meter. */
  rep: number;
  /** Bonus Encores granted (clamped to the energy cap by the RPC). */
  encoreBonus: number;
  /** A chest to open later, or null when the gig drops none. */
  chestTier: ChestTier | null;
  /** True only when a headliner gig was beaten (unlocks travel). */
  clearsHeadliner: boolean;
}

/**
 * The board reward for a server-verified gig result. `isHeadliner` is whether
 * the LANDED tile is the city's headliner (decided from board position + the
 * template, not the client).
 */
export function gigReward(grade: Grade, difficulty: Difficulty, isHeadliner: boolean): GigReward {
  const rep = Math.round(GIG_REP_BY_GRADE[grade] * DIFFICULTY_MULT[difficulty]);
  const encoreBonus = ENCORE_BONUS_BY_GRADE[grade];
  const clearsHeadliner = isHeadliner && gradeAtLeast(grade, HEADLINER_CLEAR_GRADE);

  let chestTier: ChestTier | null = null;
  if (isHeadliner) {
    chestTier = clearsHeadliner ? "headliner" : null; // only a beaten headliner drops a chest
  } else if (grade === "S") {
    chestTier = "rare";
  } else if (grade === "A") {
    chestTier = "common";
  }

  return { rep, encoreBonus, chestTier, clearsHeadliner };
}

// --- Deterministic PRNG (mulberry32) ---------------------------------------

/** Tiny seeded PRNG → [0, 1). Deterministic: same seed → same stream. */
export function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return function next(): number {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** Stable 32-bit hash of a string (for seeding a per-entity RNG, e.g. a chest id). */
export function hashSeed(s: string): number {
  let h = 2166136261 >>> 0; // FNV-1a
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

// --- The roll (skill beat-tap) ---------------------------------------------

export const MAX_ROLL_STEPS = 6;

/**
 * Steps to advance on the board. Base 1–4 is luck (seeded by the board seed +
 * a per-move nonce, so the client can't grind it); `tapAccuracy` in [0,1] is the
 * player's on-beat timing, adding up to +2. Capped at MAX_ROLL_STEPS.
 */
export function rollSteps(seed: number, nonce: number, tapAccuracy: number): number {
  const rng = mulberry32((seed ^ Math.imul(nonce, 0x9e3779b1)) >>> 0);
  const base = 1 + Math.floor(rng() * 4); // 1..4
  const acc = Math.max(0, Math.min(1, tapAccuracy));
  const bonus = acc >= 0.85 ? 2 : acc >= 0.6 ? 1 : 0;
  return Math.min(MAX_ROLL_STEPS, base + bonus);
}

/** Advance along a looping board of `tileCount` tiles. */
export function nextPosition(current: number, steps: number, tileCount: number): number {
  if (tileCount <= 1) return 0;
  return (current + steps) % tileCount;
}

// --- Chests ----------------------------------------------------------------

export interface ChestOdds {
  /** The possible Encore payouts (one is chosen uniformly). */
  encores: number[];
  /** Percent chance (0–100) the chest also grants one unlock token. */
  unlock_token_pct: number;
}

export interface ChestResult {
  encores: number;
  unlockTokens: number;
}

/** Fallback odds when a city template omits a tier (disclosed to players, §12). */
export const DEFAULT_CHEST_ODDS: Record<ChestTier, ChestOdds> = {
  common: { encores: [1, 2, 3], unlock_token_pct: 10 },
  rare: { encores: [3, 4, 5], unlock_token_pct: 30 },
  epic: { encores: [5, 8, 10], unlock_token_pct: 60 },
  headliner: { encores: [8, 12, 16], unlock_token_pct: 80 },
};

/** Roll a chest's contents with a server-supplied RNG stream. */
export function rollChest(odds: ChestOdds, rng: () => number): ChestResult {
  const pool = odds.encores.length > 0 ? odds.encores : [0];
  const encores = pool[Math.floor(rng() * pool.length)] ?? 0;
  const unlockTokens = rng() * 100 < odds.unlock_token_pct ? 1 : 0;
  return { encores, unlockTokens };
}
