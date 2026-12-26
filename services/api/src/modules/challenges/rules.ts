/**
 * CHALLENGE ADVANCE RULES (SPEC §9) — PURE, no IO. Given an active challenge,
 * the player's current progress on it, the accepted submission, and the facts
 * the store resolved for the challenge window, compute the increment and the
 * new progress, flagging a fresh completion so its reward is granted exactly
 * once.
 *
 * Challenges count ONLY from accepted submissions (the award hook) and are
 * activity/skill based — never spend based (no pay-to-win, no gambling).
 */
import type { Challenge, ChallengeAdvance, ProgressionAwardEvent } from "@songmoney/contracts";

/**
 * Window-scoped facts the pure rule cannot derive from a single event alone;
 * the store resolves them per (user, challenge window):
 *   - `stars_delta`  — new stars earned on this submission (best-rating gains).
 *   - `new_artist`   — true when this is the first play from this artist WITHIN
 *                      the challenge's window (drives `distinct_artists`).
 */
export interface ChallengeFacts {
  stars_delta: number;
  new_artist: boolean;
}

/** The increment one accepted submission contributes to a challenge. */
export function challengeIncrement(
  challenge: Challenge,
  event: ProgressionAwardEvent,
  facts: ChallengeFacts,
): number {
  switch (challenge.kind) {
    case "play_songs":
      return 1;
    case "earn_stars":
      return Math.max(0, facts.stars_delta);
    case "full_combos":
      return event.full_combo ? 1 : 0;
    case "perfect_plays":
      return event.perfect_play ? 1 : 0;
    case "accurate_plays": {
      const min = typeof challenge.params.min_accuracy === "number" ? challenge.params.min_accuracy : 1;
      return event.accuracy >= min ? 1 : 0;
    }
    case "distinct_artists":
      return facts.new_artist ? 1 : 0;
    case "score_total":
      return event.score;
    default:
      return 0;
  }
}

/**
 * Advance one challenge. Clamps at the target; `completed` is true ONLY on the
 * transition across the target (so a reward fires once). Returns null when the
 * submission does not move the challenge (so the service skips a no-op write).
 */
export function advanceChallenge(
  challenge: Challenge,
  progressBefore: number,
  alreadyCompleted: boolean,
  event: ProgressionAwardEvent,
  facts: ChallengeFacts,
): ChallengeAdvance | null {
  const inc = challengeIncrement(challenge, event, facts);
  if (inc <= 0) return null;
  const progress = Math.min(challenge.target, progressBefore + inc);
  const completed = !alreadyCompleted && progress >= challenge.target;
  return {
    challenge_id: challenge.id,
    period: challenge.period,
    progress,
    target: challenge.target,
    completed,
    reward_xp: completed ? challenge.reward_xp : 0,
  };
}
