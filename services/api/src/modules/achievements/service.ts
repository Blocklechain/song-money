/**
 * Achievements read orchestration (SPEC §9). Builds the catalog + per-player
 * progress/unlock view. Unlocks themselves are granted only by the progression
 * award hook (atomic `award_progression` RPC); this module never writes.
 */
import type { AchievementsResponse, AchievementProgress, ProgressionState } from "@songmoney/contracts";
import { ACHIEVEMENTS } from "./catalog.js";
import { progressValue } from "./rules.js";
import { supabaseAchievementStore, type AchievementStore } from "./store.js";

/** A zeroed state for an anonymous or brand-new player (progress bars at 0). */
function zeroState(userId: string): ProgressionState {
  return {
    user_id: userId,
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
    },
    updated_at: new Date().toISOString(),
  };
}

/**
 * GET /achievements. When `userId` is given the response carries unlock state +
 * progress bars; anonymous callers get the catalog with everything locked and
 * zeroed. `catalog` is always the full definition list.
 */
export async function listAchievements(
  userId: string | null,
  store: AchievementStore = supabaseAchievementStore(),
): Promise<AchievementsResponse> {
  const player = userId ? await store.loadPlayer(userId) : { unlocked: new Map<string, string>(), state: null };
  const state = player.state ?? zeroState(userId ?? "00000000-0000-4000-8000-000000000000");

  const achievements: AchievementProgress[] = ACHIEVEMENTS.map((a) => {
    const unlockedAt = player.unlocked.get(a.code) ?? null;
    const unlocked = unlockedAt !== null;
    return {
      code: a.code,
      title: a.title,
      description: a.description,
      category: a.category,
      unlocked,
      unlocked_at: unlockedAt && unlockedAt.length > 0 ? unlockedAt : null,
      progress: unlocked ? a.threshold : progressValue(a, state),
      target: a.threshold,
    };
  });

  return {
    unlocked_count: achievements.filter((a) => a.unlocked).length,
    total_count: achievements.length,
    achievements,
    catalog: [...ACHIEVEMENTS],
  };
}
