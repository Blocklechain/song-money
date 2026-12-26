/**
 * FREE-UNLOCK enforcement (SPEC §11). A song that sits in an ACTIVE campaign
 * whose free-unlock window is OPEN right now, and is flagged `free_unlock` in
 * that campaign's tracklist, may be unlocked WITHOUT spending an unlock token
 * (recorded `source = 'free_campaign'`, SPEC §10 unlock permanence).
 *
 * SERVER IS THE SOLE AUTHORITY: eligibility is derived here from the SERVER clock
 * (never a client flag). The derivation is pure (`isSongFreeUnlockable`); the
 * server-backed resolver (`resolveFreeUnlock`) reads the candidate campaigns for
 * a song and applies it. The unlocks module calls `resolveFreeUnlock` BEFORE it
 * charges a token (cross-module seam — see README rootLevelNeed).
 */
import {
  campaignStatusFromServerTime,
  isFreeUnlockOpen,
  type FreeUnlockWindow,
} from "@songmoney/contracts";
import { supabaseCampaignStore, type CampaignStore } from "./store.js";

/** One campaign that lists a song with its free-unlock flag (the store's output). */
export interface FreeUnlockCandidate {
  campaign_id: string;
  /** Whether THIS campaign flags THIS song as free-unlock-eligible. */
  free_unlock: boolean;
  status: string;
  starts_at: string | null;
  ends_at: string | null;
  free_unlock_starts_at: string | null;
  free_unlock_ends_at: string | null;
}

/** The server's free-unlock decision for one song. */
export interface FreeUnlockDecision {
  /** True → the song unlocks for free right now (no token spent). */
  eligible: boolean;
  /** The campaign that grants it (for the audit / unlock `source`), or null. */
  campaign_id: string | null;
}

/**
 * Pure: is `song` free to unlock at `now`, given every campaign that lists it?
 * A candidate grants a free unlock only when it flags the song `free_unlock`,
 * its effective status is `active` (derived from the server clock, SPEC §11),
 * AND its free-unlock window is open at `now`. Returns the first granting
 * campaign (deterministic in input order).
 */
export function isSongFreeUnlockable(
  candidates: ReadonlyArray<FreeUnlockCandidate>,
  now: Date,
): FreeUnlockDecision {
  for (const c of candidates) {
    if (!c.free_unlock) continue;
    const status = campaignStatusFromServerTime({
      status: c.status as Parameters<typeof campaignStatusFromServerTime>[0]["status"],
      starts_at: c.starts_at,
      ends_at: c.ends_at,
      now,
    });
    if (status !== "active") continue;
    const window: FreeUnlockWindow = {
      starts_at: c.free_unlock_starts_at,
      ends_at: c.free_unlock_ends_at,
    };
    if (isFreeUnlockOpen(window, now)) {
      return { eligible: true, campaign_id: c.campaign_id };
    }
  }
  return { eligible: false, campaign_id: null };
}

/**
 * Server-authoritative free-unlock check for a song (the unlocks module calls
 * this before charging a token). Reads the candidate campaigns and applies the
 * pure rule at the SERVER clock. `now`/`store` are injectable for tests.
 */
export async function resolveFreeUnlock(
  songId: string,
  now: Date = new Date(),
  store: CampaignStore = supabaseCampaignStore(),
): Promise<FreeUnlockDecision> {
  const candidates = await store.freeUnlockCandidatesForSong(songId);
  return isSongFreeUnlockable(candidates, now);
}
