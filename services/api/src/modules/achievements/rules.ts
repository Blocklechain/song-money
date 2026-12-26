/**
 * ACHIEVEMENT UNLOCK RULES (SPEC §9) — PURE, no IO. Given the player's state
 * AFTER the core award, the event, and which codes are already unlocked, decide
 * which catalog achievements newly unlock. Unlocks are permanent and one-way.
 *
 * The measured value per unlock kind is read from the post-award totals (for
 * cumulative kinds), the post-award level/stars (for progression kinds), or the
 * single event (for one-shot/per-play kinds). An achievement unlocks when its
 * measured value ≥ its threshold and it is not already unlocked.
 */
import type {
  Achievement,
  AchievementUnlock,
  ProgressionAwardEvent,
  ProgressionState,
} from "@songmoney/contracts";
import { ACHIEVEMENTS, NON_GAMEPLAY_ACHIEVEMENT_CODES } from "./catalog.js";

/** The measured value an achievement's unlock kind is compared against. */
export function measuredValue(
  a: Achievement,
  stateAfter: ProgressionState,
  event: ProgressionAwardEvent,
): number {
  const t = stateAfter.totals;
  switch (a.unlock_kind) {
    case "first_play":
      return t.songs_played;
    case "full_combo":
      return event.full_combo ? 1 : 0;
    case "perfect_play":
      return event.perfect_play ? 1 : 0;
    case "s_grade":
      return event.grade === "S" ? 1 : 0;
    case "full_combo_count":
      return t.full_combos;
    case "perfect_play_count":
      return t.perfect_plays;
    case "s_grade_count":
      return t.s_grades;
    case "songs_played_count":
      return t.songs_played;
    case "distinct_songs_count":
      return t.distinct_songs;
    case "distinct_artists_count":
      return t.distinct_artists;
    case "star_count":
      return stateAfter.stars;
    case "level_reached":
      return stateAfter.level;
    case "max_combo_reached":
      return event.max_combo;
    default:
      return 0;
  }
}

/**
 * Evaluate which catalog achievements unlock from one accepted submission.
 * `alreadyUnlocked` is the set of codes the player already holds. Returns the
 * newly-unlocked achievements (stamped with `unlocked_at = event.created_at`),
 * each carrying its `reward_xp` so the service can fold it into the grant.
 */
export function evaluateUnlocks(
  stateAfter: ProgressionState,
  event: ProgressionAwardEvent,
  alreadyUnlocked: ReadonlySet<string>,
): AchievementUnlock[] {
  const out: AchievementUnlock[] = [];
  for (const a of ACHIEVEMENTS) {
    if (alreadyUnlocked.has(a.code)) continue;
    if (NON_GAMEPLAY_ACHIEVEMENT_CODES.has(a.code)) continue;
    if (measuredValue(a, stateAfter, event) >= a.threshold) {
      out.push({
        code: a.code,
        title: a.title,
        category: a.category,
        reward_xp: a.reward_xp,
        unlocked_at: event.created_at,
      });
    }
  }
  return out;
}

/** Progress bar value for a code given a player's totals/state (for reads). */
export function progressValue(
  a: Achievement,
  stateAfter: ProgressionState,
): number {
  // Reuse measuredValue with a neutral event for cumulative/progression kinds;
  // one-shot/per-play kinds show 0/threshold until unlocked (handled by the
  // service from `player_achievements`).
  const neutral: ProgressionAwardEvent = {
    submission_id: "00000000-0000-4000-8000-000000000000",
    user_id: stateAfter.user_id,
    song_id: "00000000-0000-4000-8000-000000000000",
    artist_id: "00000000-0000-4000-8000-000000000000",
    chart_id: "00000000-0000-4000-8000-000000000000",
    difficulty: "easy",
    chart_version: 1,
    score: 0,
    max_score: 1,
    accuracy: 0,
    max_combo: 0,
    grade: "D",
    full_combo: false,
    perfect_play: false,
    personal_best: false,
    created_at: stateAfter.updated_at,
  };
  return Math.min(measuredValue(a, stateAfter, neutral), a.threshold);
}
