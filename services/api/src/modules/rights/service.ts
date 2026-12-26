/**
 * Moderation-eligibility check (SPEC §15, §18 step 13 "moderation eligibility").
 *
 * The upload pipeline calls this gate BEFORE a song advances to
 * `ready_for_publication` / `published`. A song is eligible only when no
 * moderation signal blocks it. This is a pure function over `EligibilityStore`
 * so it is deterministic and unit-tested without a database, and it is the
 * single source of truth shared by the pipeline (via the HTTP endpoint) and by
 * the admin publish/restore flows.
 */
import { z } from "zod";
import { Uuid } from "@songmoney/contracts";
import type { EligibilityStore } from "./store.js";

/** Machine-readable reasons a song is blocked from publication. */
export const EligibilityReason = z.enum([
  "song_not_found",
  "song_removed",
  "song_unpublished",
  "artist_suspended",
  "copyright_claim_active",
  "report_actioned",
]);
export type EligibilityReason = z.infer<typeof EligibilityReason>;

/** Result of a moderation-eligibility check. */
export const EligibilityResult = z.object({
  song_id: Uuid,
  eligible: z.boolean(),
  reasons: z.array(EligibilityReason),
});
export type EligibilityResult = z.infer<typeof EligibilityResult>;

/** Song statuses that a moderator has set and which block (re)publication. */
const BLOCKING_STATUSES: Record<string, EligibilityReason> = {
  removed: "song_removed",
  unpublished: "song_unpublished",
};

/**
 * Compute whether `songId` is eligible to advance to publication. Collects ALL
 * blocking reasons (not just the first) so callers can surface a complete
 * explanation. A song that does not exist is ineligible with `song_not_found`.
 */
export async function checkModerationEligibility(
  store: EligibilityStore,
  songId: string,
): Promise<EligibilityResult> {
  const song = await store.getSong(songId);
  if (!song) {
    return { song_id: songId, eligible: false, reasons: ["song_not_found"] };
  }

  const reasons: EligibilityReason[] = [];

  const statusReason = BLOCKING_STATUSES[song.status];
  if (statusReason) reasons.push(statusReason);

  const [suspended, copyright, actionedReport] = await Promise.all([
    store.isArtistSuspended(song.artist_id),
    store.hasActiveCopyrightClaim(songId),
    store.hasActionedReport(songId),
  ]);

  if (suspended) reasons.push("artist_suspended");
  if (copyright) reasons.push("copyright_claim_active");
  if (actionedReport) reasons.push("report_actioned");

  return { song_id: songId, eligible: reasons.length === 0, reasons };
}
