/**
 * CAMPAIGN-GOAL evaluation rules (SPEC §11) — PURE, no IO. Mirrored from the
 * challenges rules pattern (challenges/rules.ts): given a campaign goal, the
 * accepted ranked submission, and the window-scoped facts the store resolved,
 * decide whether this submission ADVANCES (and/or COMPLETES) the goal and build
 * the server-authoritative progress snapshot.
 *
 * Campaign goals are COSMETIC / noncompetitive (SPEC §9/§11): the reward is a
 * profile badge, never competitive advantage or spendable value. They advance
 * ONLY from accepted gameplay (the scores accepted-submission hook) — never from
 * spend, and never from a client-reported total.
 */
import type { CampaignGoal, Difficulty, ProgressionAwardEvent } from "@songmoney/contracts";

/** Every difficulty tier a track must be completed on for `complete_all`. */
const ALL_DIFFICULTIES: readonly Difficulty[] = ["easy", "medium", "hard"];

/**
 * Window-scoped facts the pure rule cannot derive from a single event; the store
 * resolves them per (user, campaign) from ACCEPTED submissions:
 *   - `difficultiesForSong`   distinct difficulties the user has accepted plays
 *                             of for the PLAYED song (incl. this submission).
 *   - `completedSongsInCampaign` distinct campaign-tracklist song ids the user
 *                             has an accepted play of (incl. this submission).
 *   - `campaignSongIds`       the campaign's full tracklist (completion target).
 */
export interface GoalFacts {
  difficultiesForSong: ReadonlyArray<Difficulty>;
  completedSongsInCampaign: ReadonlyArray<string>;
  campaignSongIds: ReadonlyArray<string>;
}

/** The server-authoritative outcome of evaluating one goal for one submission. */
export interface CampaignGoalOutcome {
  goal_id: string;
  /** JSON progress snapshot (recomputed from derived state — idempotent). */
  progress: Record<string, unknown>;
  /** True when the goal is satisfied as of this submission. */
  completed: boolean;
}

function uniq<T>(xs: ReadonlyArray<T>): T[] {
  return [...new Set(xs)];
}

/**
 * Evaluate ONE campaign goal against an accepted submission + facts. Returns the
 * progress snapshot when the submission TOUCHES the goal (so participation is
 * recorded), or `null` when it is irrelevant to this goal (e.g. a non-S grade for
 * `s_grade_any`), so the caller writes no no-op row. Deterministic: the snapshot
 * is a function of the derived facts, so re-evaluating the same submission yields
 * the same result (idempotent upsert).
 */
export function evaluateCampaignGoal(
  goal: CampaignGoal,
  event: ProgressionAwardEvent,
  facts: GoalFacts,
): CampaignGoalOutcome | null {
  switch (goal.kind) {
    case "s_grade_any":
      if (event.grade !== "S") return null;
      return { goal_id: goal.id, progress: { grade: "S" }, completed: true };

    case "full_combo":
      if (!event.full_combo) return null;
      return { goal_id: goal.id, progress: { full_combo: true }, completed: true };

    case "finish_on_hard":
      if (event.difficulty !== "hard") return null;
      return { goal_id: goal.id, progress: { difficulty: "hard" }, completed: true };

    case "complete_all": {
      const have = uniq(facts.difficultiesForSong).filter((d) => ALL_DIFFICULTIES.includes(d));
      const completed = ALL_DIFFICULTIES.every((d) => have.includes(d));
      return {
        goal_id: goal.id,
        progress: { song_id: event.song_id, difficulties: have.sort(), of: ALL_DIFFICULTIES.length },
        completed,
      };
    }

    case "complete_every_track": {
      const target = uniq(facts.campaignSongIds);
      const done = uniq(facts.completedSongsInCampaign).filter((id) => target.includes(id));
      const completed = target.length > 0 && target.every((id) => done.includes(id));
      return {
        goal_id: goal.id,
        progress: { completed_tracks: done.length, of: target.length },
        completed,
      };
    }

    default:
      return null;
  }
}
