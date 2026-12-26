/**
 * Challenges data access (SPEC §9, §17) behind the `ChallengeStore` seam. The
 * active daily/weekly challenges are computed deterministically from server time
 * (`rotation.ts`) and need no table; this store reads the caller's PROGRESS
 * (`challenge_progress`, owned by migration 0008). Progress WRITES happen only
 * inside the atomic `award_progression` RPC (progression module).
 */
import { AppError } from "@songmoney/shared";
import { db } from "../../db.js";

/** A player's stored progress against one challenge instance. */
export interface ChallengeProgressRow {
  progress: number;
  completed: boolean;
  completed_at: string | null;
  reward_claimed: boolean;
}

export interface ChallengeStore {
  /** Progress for the given challenge ids (missing → not started). */
  loadProgress(userId: string, challengeIds: string[]): Promise<Record<string, ChallengeProgressRow>>;
}

export function supabaseChallengeStore(): ChallengeStore {
  return {
    async loadProgress(userId, challengeIds) {
      if (challengeIds.length === 0) return {};
      const { data, error } = await db()
        .from("challenge_progress")
        .select("challenge_id, progress, completed, completed_at, reward_claimed")
        .eq("user_id", userId)
        .in("challenge_id", challengeIds);
      if (error) {
        const msg = (error.message ?? "").toLowerCase();
        // Before migration 0008 the table is absent — treat as no progress.
        if (msg.includes("does not exist")) return {};
        throw AppError.internal(`challenges: progress read failed: ${error.message}`);
      }
      const out: Record<string, ChallengeProgressRow> = {};
      for (const r of data ?? []) {
        out[r.challenge_id as string] = {
          progress: Number(r.progress ?? 0),
          completed: Boolean(r.completed),
          completed_at: (r.completed_at as string | null) ?? null,
          reward_claimed: Boolean(r.reward_claimed),
        };
      }
      return out;
    },
  };
}
