/**
 * THE ACHIEVEMENT CATALOG (SPEC §9) — the canonical definitions + their unlock
 * triggers. This is the source of truth the award engine evaluates against and
 * the `GET /achievements` catalog read returns. It is kept in step with the
 * seed rows in `supabase/migrations/0008_progression_challenges.sql` (same
 * codes/titles/categories); the migration seeds the `achievements` table for
 * public catalog reads, and this module owns the TRIGGER semantics (SPEC §9
 * "achievements, full-combo & perfect-play milestones, discovery milestones").
 *
 * All rewards are cosmetic/noncompetitive XP (SPEC §9 — no competitive
 * advantage, no pay-to-win).
 */
import type { Achievement } from "@songmoney/contracts";

/** The full achievement catalog (stable `code` is the key everywhere). */
export const ACHIEVEMENTS: readonly Achievement[] = [
  // --- Milestones (first-time) ---------------------------------------------
  {
    code: "first_play",
    title: "First Steps",
    description: "Complete your first ranked song.",
    category: "milestone",
    unlock_kind: "first_play",
    threshold: 1,
    reward_xp: 50,
  },
  // --- Skill (one-shot) -----------------------------------------------------
  {
    code: "first_full_combo",
    title: "Unbroken",
    description: "Land your first full combo.",
    category: "skill",
    unlock_kind: "full_combo",
    threshold: 1,
    reward_xp: 75,
  },
  {
    code: "first_perfect",
    title: "Flawless",
    description: "Achieve your first perfect play.",
    category: "skill",
    unlock_kind: "perfect_play",
    threshold: 1,
    reward_xp: 150,
  },
  {
    code: "first_s_grade",
    title: "S-Rank",
    description: "Earn your first S grade.",
    category: "skill",
    unlock_kind: "s_grade",
    threshold: 1,
    reward_xp: 100,
  },
  // --- Skill (cumulative) ---------------------------------------------------
  {
    code: "full_combo_10",
    title: "Combo Machine",
    description: "Land 10 full combos.",
    category: "skill",
    unlock_kind: "full_combo_count",
    threshold: 10,
    reward_xp: 200,
  },
  {
    code: "perfect_10",
    title: "Perfectionist",
    description: "Land 10 perfect plays.",
    category: "skill",
    unlock_kind: "perfect_play_count",
    threshold: 10,
    reward_xp: 300,
  },
  {
    code: "s_grade_25",
    title: "Apex",
    description: "Earn 25 S grades.",
    category: "skill",
    unlock_kind: "s_grade_count",
    threshold: 25,
    reward_xp: 400,
  },
  {
    code: "combo_500",
    title: "In The Zone",
    description: "Reach a 500-note combo in a single play.",
    category: "skill",
    unlock_kind: "max_combo_reached",
    threshold: 500,
    reward_xp: 250,
  },
  // --- Discovery ------------------------------------------------------------
  {
    code: "discover_10_songs",
    title: "Crate Digger",
    description: "Play 10 different songs.",
    category: "discovery",
    unlock_kind: "distinct_songs_count",
    threshold: 10,
    reward_xp: 150,
  },
  {
    code: "discover_50_songs",
    title: "Tastemaker",
    description: "Play 50 different songs.",
    category: "discovery",
    unlock_kind: "distinct_songs_count",
    threshold: 50,
    reward_xp: 400,
  },
  {
    code: "discover_10_artists",
    title: "Scene Explorer",
    description: "Play songs from 10 different artists.",
    category: "discovery",
    unlock_kind: "distinct_artists_count",
    threshold: 10,
    reward_xp: 250,
  },
  // --- Progression ----------------------------------------------------------
  {
    code: "songs_100",
    title: "Regular",
    description: "Complete 100 ranked plays.",
    category: "progression",
    unlock_kind: "songs_played_count",
    threshold: 100,
    reward_xp: 300,
  },
  {
    code: "level_10",
    title: "Finding Your Rhythm",
    description: "Reach level 10.",
    category: "progression",
    unlock_kind: "level_reached",
    threshold: 10,
    reward_xp: 0,
  },
  {
    code: "level_50",
    title: "Seasoned",
    description: "Reach level 50.",
    category: "progression",
    unlock_kind: "level_reached",
    threshold: 50,
    reward_xp: 0,
  },
  {
    code: "stars_100",
    title: "Star Collector",
    description: "Earn 100 stars.",
    category: "progression",
    unlock_kind: "star_count",
    threshold: 100,
    reward_xp: 300,
  },
  // --- Artist ---------------------------------------------------------------
  {
    code: "first_publish",
    title: "Debut",
    description: "Publish your first song as an artist.",
    category: "artist",
    unlock_kind: "songs_played_count", // not gameplay-driven; unlocked by the artist subsystem
    threshold: 1,
    reward_xp: 0,
  },
];

/** Index the catalog by code for O(1) lookup. */
export const ACHIEVEMENTS_BY_CODE: ReadonlyMap<string, Achievement> = new Map(
  ACHIEVEMENTS.map((a) => [a.code, a]),
);

/**
 * Codes that are NOT driven by the gameplay award hook (another subsystem owns
 * the unlock — e.g. `first_publish` is granted by the artist/publish flow). The
 * award engine skips these so it never mis-triggers them from a play event.
 */
export const NON_GAMEPLAY_ACHIEVEMENT_CODES: ReadonlySet<string> = new Set(["first_publish"]);
