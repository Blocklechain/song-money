/**
 * CAMPAIGN pure rule helpers (SPEC §11). Deterministic, side-effect-free, and
 * server-time driven: the effective status derivation is the SAME pure function
 * the client mirrors (`campaignStatusFromServerTime` in @songmoney/contracts), so
 * the portal, the in-game campaign page, and the server never disagree about
 * whether a campaign is scheduled / active / expired. The sweep RPC persists this
 * derived value for published rows (no cron — SPEC §11).
 *
 * NO write logic lives here; this module computes, it never mutates.
 */
import { AppError } from "@songmoney/shared";
import {
  campaignStatusFromServerTime,
  isCampaignPublic,
  type CampaignStatus,
} from "@songmoney/contracts";

export { campaignStatusFromServerTime, isCampaignPublic };

/** The stored lifecycle + window of a campaign (the inputs to the derivation). */
export interface CampaignLifecycleInput {
  /** Raw stored status (`campaigns.status`); narrowed to CampaignStatus here. */
  status: string;
  starts_at: string | null;
  ends_at: string | null;
}

/** The effective (server-time-derived) status of a campaign at `now`. */
export function effectiveStatus(row: CampaignLifecycleInput, now: Date): CampaignStatus {
  return campaignStatusFromServerTime({
    status: row.status as CampaignStatus,
    starts_at: row.starts_at,
    ends_at: row.ends_at,
    now,
  });
}

/**
 * Validate an ordered tracklist before persistence (SPEC §11 ordered tracklist):
 * positions and song ids must each be unique within the campaign. Pure — raises a
 * typed validation error so the route surfaces field-level detail.
 */
export function assertTracklistValid(
  songs: ReadonlyArray<{ song_id: string; position: number }>,
): void {
  if (songs.length === 0) {
    throw AppError.validation("A campaign needs at least one track");
  }
  const positions = new Set<number>();
  const songIds = new Set<string>();
  for (const s of songs) {
    if (positions.has(s.position)) {
      throw AppError.validation("Duplicate tracklist position", { position: s.position });
    }
    if (songIds.has(s.song_id)) {
      throw AppError.validation("Duplicate song in tracklist", { song_id: s.song_id });
    }
    positions.add(s.position);
    songIds.add(s.song_id);
  }
}

/**
 * Validate a schedule window (SPEC §11): `ends_at` must not precede `starts_at`.
 * Mirrors the `campaigns_window_ck` DB constraint so the API rejects early with a
 * clear message instead of surfacing a raw constraint violation.
 */
export function assertWindowValid(startsAt: string | null, endsAt: string | null): void {
  if (startsAt && endsAt && Date.parse(endsAt) < Date.parse(startsAt)) {
    throw AppError.validation("Campaign end must not precede its start", {
      starts_at: startsAt,
      ends_at: endsAt,
    });
  }
}

/**
 * Ownership + rights guard for the songs a campaign promotes (SPEC §11, §16,
 * §19). A campaign may ONLY contain songs the artist OWNS and has PUBLISHED —
 * `allowed` is the subset of `requested` the store resolved as owned + published.
 * This is how a campaign honours the publish entitlement: a song reaches a
 * campaign only after it was published (which consumed one upload token and
 * passed the mandatory rights attestation at upload — SPEC §10, §19). Pure: the
 * store does the lookup, this asserts the set relationship. Raises a typed
 * validation error naming the offending ids (never leaks which songs exist).
 */
export function assertSongsOwnedAndPublished(
  requested: ReadonlyArray<string>,
  allowed: ReadonlySet<string>,
): void {
  const bad = [...new Set(requested)].filter((id) => !allowed.has(id));
  if (bad.length > 0) {
    throw AppError.validation(
      "A campaign may only include songs you own and have published",
      { song_ids: bad },
    );
  }
}
