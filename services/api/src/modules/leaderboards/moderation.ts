/**
 * Leaderboard moderation (SPEC §16 "leaderboard moderation"). An admin flags /
 * unflags / removes / restores a ranked submission; visibility is driven by the
 * submission's `flagged` flag (a flagged or removed entry is hidden from every
 * ranking — enforced in `store.rankableRows`). The flag/remove vs unflag/restore
 * decision is PURE and unit-tested (SPEC §23).
 *
 * The admin route is auth-gated by the shared `requireAdmin` (admin module).
 */
import { AppError } from "@songmoney/shared";
import type { LeaderboardModerationAction, LeaderboardModerationResult } from "@songmoney/contracts";
import { logger } from "../../logger.js";
import type { LeaderboardStore } from "./store.js";

/** Whether the entry should be FLAGGED (hidden) after an action. Pure. */
export function flaggedAfter(action: LeaderboardModerationAction): boolean {
  // flag + remove hide the entry; unflag + restore make it visible again.
  return action === "flag" || action === "remove";
}

/** The durable `moderation_actions.action` enum value an action is audited as. */
export function auditActionFor(flagged: boolean): "hide_leaderboard_entry" | "restore_leaderboard_entry" {
  return flagged ? "hide_leaderboard_entry" : "restore_leaderboard_entry";
}

/**
 * Apply an admin moderation action to a submission's leaderboard visibility.
 * Returns the resulting visibility; a missing submission is a 404.
 *
 * AUDIT (rootLevelNeed #2, now landed in 0007_leaderboards.sql): the store
 * writes a DURABLE `moderation_actions` row (action `hide_leaderboard_entry` /
 * `restore_leaderboard_entry`) in the same transaction as the visibility flip +
 * the next-best re-point, so a hidden best falls back to the player's next
 * legitimate score rather than dropping them entirely. The admin's own
 * `action` + notes are also logged for operational traceability.
 */
export async function moderateEntry(
  store: LeaderboardStore,
  actorId: string,
  submissionId: string,
  action: LeaderboardModerationAction,
  notes?: string,
): Promise<LeaderboardModerationResult> {
  const flagged = flaggedAfter(action);
  const { exists } = await store.moderateSubmission(submissionId, flagged, actorId, auditActionFor(flagged), notes);
  if (!exists) throw AppError.notFound("Submission not found");
  logger().info("leaderboard.moderation", { actorId, submissionId, action, flagged, notes: notes ?? null });
  return {
    submission_id: submissionId,
    action,
    flagged,
    visible: !flagged,
    created_at: new Date().toISOString(),
  };
}
