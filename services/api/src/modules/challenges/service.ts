/**
 * Challenges read orchestration (SPEC §9 retention). Resolves the deterministic
 * daily + weekly challenges for the current SERVER-TIME window and overlays the
 * caller's progress. Progress is advanced only by the progression award hook
 * (atomic `award_progression` RPC); this module never writes.
 */
import type { Challenge, ChallengeProgress, ChallengesResponse, ChallengeStatus } from "@songmoney/contracts";
import { activeChallenges } from "./rotation.js";
import { supabaseChallengeStore, type ChallengeProgressRow, type ChallengeStore } from "./store.js";

function toProgress(challenge: Challenge, now: Date, row: ChallengeProgressRow | undefined): ChallengeProgress {
  const progress = Math.min(challenge.target, row?.progress ?? 0);
  const completed = row?.completed ?? false;
  const expired = now.getTime() >= new Date(challenge.ends_at).getTime();
  const status: ChallengeStatus = completed ? "completed" : expired ? "expired" : "active";
  return {
    challenge,
    status,
    progress,
    target: challenge.target,
    completed_at: row?.completed_at ?? null,
    reward_claimed: row?.reward_claimed ?? false,
  };
}

/**
 * GET /challenges. Returns the current daily + weekly challenge(s) with the
 * caller's progress (zeroed for anonymous callers), plus `server_time` so the
 * client shows an accurate countdown without trusting its own clock.
 */
export async function getChallenges(
  userId: string | null,
  now: Date = new Date(),
  store: ChallengeStore = supabaseChallengeStore(),
): Promise<ChallengesResponse> {
  const { daily, weekly } = activeChallenges(now);
  const progress = userId ? await store.loadProgress(userId, [daily.id, weekly.id]) : {};
  return {
    server_time: now.toISOString(),
    daily: [toProgress(daily, now, progress[daily.id])],
    weekly: [toProgress(weekly, now, progress[weekly.id])],
  };
}
