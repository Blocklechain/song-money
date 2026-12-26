/**
 * Progression orchestration (SPEC §9). The AWARD HOOK the scores subsystem
 * calls once per ACCEPTED ranked submission, plus the player-facing read.
 *
 * `awardForAcceptedSubmission` is the single entry point that:
 *   1. dedupes by `submission_id` (exactly-once award — idempotent replay);
 *   2. loads the prior state + context + active challenges (store);
 *   3. runs the PURE engines — core XP/level/rank/stars (award.ts), achievement
 *      unlocks (achievements/rules), challenge advances (challenges/rules);
 *   4. folds the achievement + challenge reward XP back into the grant;
 *   5. persists everything in ONE atomic, idempotent RPC (store.commitAward).
 *
 * NOTHING here trusts client input: the caller passes only the authoritative
 * `ProgressionAwardEvent` built from the server recompute (SPEC §16).
 */
import { AppError } from "@songmoney/shared";
import type {
  ProgressionAwardEvent,
  ProgressionAwardResult,
  ProgressionResponse,
  XpBreakdown,
} from "@songmoney/contracts";
import { ProgressionAwardEvent as AwardEventSchema, levelForXp, xpToReachLevel } from "@songmoney/contracts";
import { logger } from "../../logger.js";
import { evaluateUnlocks } from "../achievements/rules.js";
import { advanceChallenge } from "../challenges/rules.js";
import { applyCoreAward } from "./award.js";
import { supabaseProgressionStore, type ChallengeUpdate, type ProgressionStore } from "./store.js";

/**
 * Award progression for ONE accepted ranked submission (SPEC §9/§16). Idempotent
 * per `submission_id`. A flagged submission must never be passed here — the
 * scores hook fires only for accepted results (docs/PROGRESSION.md §Hook).
 */
export async function awardForAcceptedSubmission(
  rawEvent: ProgressionAwardEvent,
  now: Date = new Date(),
  store: ProgressionStore = supabaseProgressionStore(),
): Promise<ProgressionAwardResult> {
  const event = AwardEventSchema.parse(rawEvent);

  // 1. Idempotency — re-firing the same submission returns the stored result.
  const prior = await store.awardedResult(event.submission_id);
  if (prior) return { ...prior, duplicate: true };

  // 2. Context.
  const ctx = await store.loadAwardContext(event);
  const challengeState = await store.loadChallengeState(event.user_id, event, now);

  // 3a. Core award (no bonus yet — we need the post-core state to evaluate
  //     achievements, whose reward XP then folds back in).
  const core = applyCoreAward(event, ctx);

  // 3b. Achievement unlocks against the post-core state.
  const unlocks = evaluateUnlocks(core.state, event, ctx.already_unlocked);
  const achievementBonus = unlocks.reduce((s, u) => s + u.reward_xp, 0);

  // 3c. Challenge advances. `earn_stars` facts use the core star delta.
  const challengeUpdates: ChallengeUpdate[] = [];
  let challengeBonus = 0;
  const advances = [];
  for (const ch of [challengeState.daily, challengeState.weekly]) {
    const prog = challengeState.progress[ch.id] ?? { progress: 0, completed: false, reward_claimed: false };
    const facts = {
      ...(challengeState.facts[ch.id] ?? { stars_delta: 0, new_artist: false }),
      stars_delta: challengeState.facts[ch.id]?.stars_delta ?? core.stars_delta,
    };
    const adv = advanceChallenge(ch, prog.progress, prog.completed, event, facts);
    if (!adv) continue;
    challengeBonus += adv.reward_xp;
    advances.push(adv);
    challengeUpdates.push({
      challenge_id: ch.id,
      period: ch.period,
      period_key: ch.period_key,
      kind: ch.kind,
      title: ch.title,
      description: ch.description,
      target: ch.target,
      params: ch.params,
      reward_xp: ch.reward_xp,
      reward_badge: ch.reward_badge,
      starts_at: ch.starts_at,
      ends_at: ch.ends_at,
      progress: adv.progress,
      completed: adv.completed,
    });
  }

  // 4. Re-run the core award WITH the resolved bonus XP so level/rank reflect it.
  const finalCore = applyCoreAward(event, ctx, {
    achievement: achievementBonus,
    challenge: challengeBonus,
  });
  const xp: XpBreakdown = finalCore.xp;

  const result: ProgressionAwardResult = {
    submission_id: event.submission_id,
    duplicate: false,
    xp_awarded: xp.total,
    xp_breakdown: xp,
    leveled_up: finalCore.leveled_up,
    previous_level: finalCore.previous_level,
    new_level: finalCore.new_level,
    rank_changed: finalCore.previous_rank !== finalCore.new_rank,
    previous_rank: finalCore.previous_rank,
    new_rank: finalCore.new_rank,
    stars_delta: finalCore.stars_delta,
    chart_stars: finalCore.chart_stars,
    state: finalCore.state,
    achievements_unlocked: unlocks,
    challenges_advanced: advances,
  };

  // 5. Atomic, idempotent persist.
  const committed = await store.commitAward({
    submission_id: event.submission_id,
    user_id: event.user_id,
    song_id: event.song_id,
    difficulty: event.difficulty,
    chart_stars: finalCore.chart_stars,
    xp_delta: xp.total,
    new_state: finalCore.state,
    stars_delta: finalCore.stars_delta,
    achievement_codes: unlocks.map((u) => u.code),
    challenge_updates: challengeUpdates,
    result,
  });
  // Stamp the authoritative persisted time onto the returned state.
  result.state = { ...finalCore.state, updated_at: committed.created_at };

  logger().info("progression.award", {
    submissionId: event.submission_id,
    userId: event.user_id,
    xp: xp.total,
    multiplier: xp.multiplier,
    leveledUp: finalCore.leveled_up,
    newLevel: finalCore.new_level,
    rankChanged: result.rank_changed,
    starsDelta: finalCore.stars_delta,
    achievements: unlocks.length,
    challenges: advances.length,
  });

  return result;
}

/** Build the player-facing progression read (GET /progression). */
export async function getProgression(
  userId: string,
  store: ProgressionStore = supabaseProgressionStore(),
): Promise<ProgressionResponse> {
  const loaded = await store.getProgression(userId);
  const state =
    loaded?.state ??
    ({
      user_id: userId,
      xp: 0,
      level: 1,
      rank: "rookie" as const,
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
    } satisfies ProgressionResponse["state"]);

  const floor = xpToReachLevel(state.level);
  const atMax = state.level >= levelForXp(Number.MAX_SAFE_INTEGER);
  const nextFloor = atMax ? null : xpToReachLevel(state.level + 1);
  return {
    state,
    level_xp_floor: floor,
    next_level_xp: nextFloor,
    xp_into_level: state.xp - floor,
    xp_for_level: nextFloor === null ? 0 : nextFloor - floor,
    song_stars: loaded?.song_stars ?? [],
  };
}

/** Guard: the award hook must never be handed a flagged submission (SPEC §16). */
export function assertAccepted(outcome: "accepted" | "flagged"): void {
  if (outcome !== "accepted") {
    throw AppError.badRequest("progression: refusing to award a non-accepted submission");
  }
}
