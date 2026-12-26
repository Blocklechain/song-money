/**
 * CAMPAIGN orchestration (SPEC §11). Composes the pure rules (status derivation,
 * tracklist/window validation) with the store. READS build the campaign-page /
 * list DTOs with the SERVER-derived effective status; WRITES are the atomic,
 * server-authoritative create/publish/schedule/featured-request operations the
 * campaigns-api build agent fills against the 0009 RPCs (the orchestration
 * signatures + validation are laid out here so the seam is explicit).
 *
 * SERVER IS THE SOLE AUTHORITY: nothing here accepts an effective status, a
 * `featured` flag, or a participation total from a client.
 */
import { AppError } from "@songmoney/shared";
import type {
  AdvancedCampaignInput,
  CampaignDetail,
  CampaignGoal,
  CampaignListResponse,
  CampaignPublishResult,
  CampaignSong,
  CampaignStatus,
  CampaignSummary,
  FeaturedPlacementRequest,
  LeaderboardResponse,
  QuickCampaignInput,
  UpdateCampaignScheduleInput,
} from "@songmoney/contracts";
import { logger } from "../../logger.js";
import { decodeOffset } from "./cursor.js";
import {
  assertSongsOwnedAndPublished,
  assertTracklistValid,
  assertWindowValid,
  effectiveStatus,
  isCampaignPublic,
} from "./rules.js";
import {
  buildCampaignLeaderboard,
  defaultCampaignLeaderboardDeps,
  type CampaignLeaderboardDeps,
} from "./leaderboard.js";
import {
  rowToCampaign,
  supabaseCampaignStore,
  type CampaignRow,
  type CampaignStore,
  type PublishCampaignInput,
} from "./store.js";

/** Map the client publish intent to the STORED lifecycle (never an effective status). */
function storedStatusFor(mode: "draft" | "publish"): PublishCampaignInput["status"] {
  return mode === "publish" ? "active" : "draft";
}

/** Build the publish result DTO for a persisted campaign row. */
async function toPublishResult(
  row: CampaignRow,
  now: Date,
  store: CampaignStore,
  includeFeaturedRequest: boolean,
): Promise<CampaignPublishResult> {
  const featured_request = includeFeaturedRequest ? await store.getFeaturedRequest(row.id) : null;
  return {
    campaign: rowToCampaign(row),
    effective_status: effectiveStatus(row, now),
    server_time: now.toISOString(),
    featured_request,
  };
}

function toSummary(row: CampaignRow, trackCount: number, now: Date): CampaignSummary {
  return {
    id: row.id,
    artist_id: row.artist_id,
    title: row.title,
    cover_asset_id: row.cover_asset_id,
    effective_status: effectiveStatus(row, now),
    featured: row.featured,
    starts_at: row.starts_at,
    ends_at: row.ends_at,
    track_count: trackCount,
  };
}

/**
 * Best-effort lazy status sweep (SPEC §11 / PHASE6 §2). Piggy-backed on campaign
 * reads to keep the STORED `campaigns.status` column warm as an OPTIMIZATION only
 * — reads already derive the live status, so this never affects correctness and
 * must never fail a read (a not-yet-applied sweep RPC is swallowed).
 */
async function lazySweep(now: Date, store: CampaignStore): Promise<void> {
  try {
    await store.sweepStatuses(now);
  } catch (err) {
    logger().warn("campaigns.lazySweep skipped (swallowed)", {
      error: err instanceof Error ? err.message : String(err),
    });
  }
}

/**
 * GET /campaigns — public campaigns for in-game discovery. The stored `status`
 * filter in the store is only a coarse pre-filter; the PUBLIC visibility decision
 * is made here from the EFFECTIVE server-time status, so a campaign whose stored
 * status is 'active' but whose window has not started (effectively 'scheduled')
 * or has ended ('expired' before a sweep) is judged by the clock, never by a
 * possibly-stale column — correctness never depends on the sweep (SPEC §11).
 */
export async function listPublicCampaigns(
  limit: number,
  cursor: string | null,
  now: Date = new Date(),
  store: CampaignStore = supabaseCampaignStore(),
): Promise<CampaignListResponse> {
  await lazySweep(now, store);
  const { rows, nextCursor } = await store.listPublicCampaigns(limit, cursor);
  const items: CampaignSummary[] = [];
  for (const row of rows) {
    // Moderation takedown (SPEC §15): a hidden campaign never surfaces publicly
    // (the store already filters; this is the in-code backstop, tested headless).
    if (row.moderation_hidden) continue;
    // Derive the effective status from the server clock; a scheduled (future-start)
    // or not-yet-swept campaign must NOT leak into public discovery (SPEC §11).
    if (!isCampaignPublic(effectiveStatus(row, now))) continue;
    const count = await store.trackCount(row.id);
    items.push(toSummary(row, count, now));
  }
  return { items, nextCursor };
}

/** GET /campaigns/mine — the authenticated artist's campaigns (any lifecycle). */
export async function listArtistCampaigns(
  artistId: string,
  limit: number,
  cursor: string | null,
  now: Date = new Date(),
  store: CampaignStore = supabaseCampaignStore(),
): Promise<CampaignListResponse> {
  const { rows, nextCursor } = await store.listArtistCampaigns(artistId, limit, cursor);
  const items: CampaignSummary[] = [];
  for (const row of rows) {
    const count = await store.trackCount(row.id);
    items.push(toSummary(row, count, now));
  }
  return { items, nextCursor };
}

/**
 * GET /campaigns/:id — a campaign with its effective status, tracklist and goals.
 * `viewerArtistId` (the caller's artist profile, if any) gates visibility: a
 * draft / scheduled / archived campaign is visible only to its owner; everyone
 * else sees only active/expired campaigns (SPEC §11 read-only history).
 */
export async function getCampaignDetail(
  campaignId: string,
  viewerArtistId: string | null,
  now: Date = new Date(),
  store: CampaignStore = supabaseCampaignStore(),
): Promise<CampaignDetail> {
  await lazySweep(now, store);
  const row = await store.getCampaign(campaignId);
  if (!row || row.moderation_hidden) throw AppError.notFound("Campaign not found");
  const eff = effectiveStatus(row, now);
  const isOwner = viewerArtistId !== null && viewerArtistId === row.artist_id;
  if (!isOwner && !isCampaignPublic(eff)) {
    // Do not reveal the existence of a non-public campaign to non-owners.
    throw AppError.notFound("Campaign not found");
  }
  const [songs, goals, featured] = await Promise.all([
    store.getCampaignSongs(campaignId),
    store.getCampaignGoals(campaignId),
    isOwner ? store.getFeaturedRequest(campaignId) : Promise.resolve<FeaturedPlacementRequest | null>(null),
  ]);
  return {
    campaign: rowToCampaign(row),
    effective_status: eff,
    server_time: now.toISOString(),
    songs,
    goals,
    featured_request: featured,
  };
}

/* ========================================================================== *
 * Writes — atomic server-authoritative operations (build-agent seams)
 * ========================================================================== */

/**
 * POST /campaigns/quick — Quick Campaign Maker (SPEC §11). Validates the window,
 * the ordered selection, and that every selected song is OWNED + PUBLISHED by the
 * caller (the publish-entitlement + rights guard — a song reaches a campaign only
 * after it was published, which consumed an upload token and passed the mandatory
 * rights attestation; SPEC §10, §19). Then persists atomically via the
 * `publish_campaign` RPC (0009) and returns the server-derived status. One unlock
 * policy (`free_unlock_all`) applies to every selected song.
 */
export async function createQuickCampaign(
  artistId: string,
  input: QuickCampaignInput,
  now: Date = new Date(),
  store: CampaignStore = supabaseCampaignStore(),
): Promise<CampaignPublishResult> {
  assertWindowValid(input.starts_at, input.ends_at);
  assertWindowValid(input.free_unlock_window.starts_at, input.free_unlock_window.ends_at);
  const tracklist = input.song_ids.map((song_id, i) => ({ song_id, position: i }));
  assertTracklistValid(tracklist);
  const allowed = await store.ownedPublishedSongIds(artistId, input.song_ids);
  assertSongsOwnedAndPublished(input.song_ids, allowed);

  const persist: PublishCampaignInput = {
    campaign_id: null,
    artist_id: artistId,
    title: input.title,
    description: null,
    cover_asset_id: input.cover_asset_id,
    starts_at: input.starts_at,
    ends_at: input.ends_at,
    visualizer_mode: input.visualizer_mode,
    visualizer_intensity: input.visualizer_intensity,
    visualizer_palette: input.visualizer_palette,
    free_unlock_starts_at: input.free_unlock_window.starts_at,
    free_unlock_ends_at: input.free_unlock_window.ends_at,
    status: storedStatusFor(input.publish_mode),
    songs: tracklist.map((t) => ({
      song_id: t.song_id,
      position: t.position,
      free_unlock: input.free_unlock_all,
      visualizer_override: null,
    })),
    goals: [],
    request_featured: false,
    featured_request_note: null,
  };
  logger().info("campaigns.quick.persist", { tracks: tracklist.length, mode: input.publish_mode });
  const row = await store.publishCampaign(persist);
  return toPublishResult(row, now, store, false);
}

/**
 * POST /campaigns/advanced — Advanced Console (SPEC §11): full control over the
 * ordered tracklist (with per-song overrides), visualizer defaults, free-unlock
 * window, goals, and an optional featured-placement request. Same ownership +
 * rights guard as the quick path.
 */
export async function createAdvancedCampaign(
  artistId: string,
  input: AdvancedCampaignInput,
  now: Date = new Date(),
  store: CampaignStore = supabaseCampaignStore(),
): Promise<CampaignPublishResult> {
  assertWindowValid(input.starts_at, input.ends_at);
  assertWindowValid(input.free_unlock_window.starts_at, input.free_unlock_window.ends_at);
  assertTracklistValid(input.songs);
  const songIds = input.songs.map((s) => s.song_id);
  const allowed = await store.ownedPublishedSongIds(artistId, songIds);
  assertSongsOwnedAndPublished(songIds, allowed);

  const persist: PublishCampaignInput = {
    campaign_id: null,
    artist_id: artistId,
    title: input.title,
    description: input.description,
    cover_asset_id: input.cover_asset_id,
    starts_at: input.starts_at,
    ends_at: input.ends_at,
    visualizer_mode: input.visualizer.mode,
    visualizer_intensity: input.visualizer.intensity,
    visualizer_palette: input.visualizer.palette,
    free_unlock_starts_at: input.free_unlock_window.starts_at,
    free_unlock_ends_at: input.free_unlock_window.ends_at,
    status: storedStatusFor(input.publish_mode),
    songs: input.songs.map((s) => ({
      song_id: s.song_id,
      position: s.position,
      free_unlock: s.free_unlock,
      visualizer_override: s.visualizer_override,
    })),
    goals: input.goals.map((g) => ({
      kind: g.kind,
      params: g.params,
      reward_badge: g.reward_badge,
    })),
    request_featured: input.request_featured,
    featured_request_note: input.featured_request_note,
  };
  logger().info("campaigns.advanced.persist", {
    tracks: input.songs.length,
    goals: input.goals.length,
    featured: input.request_featured,
  });
  const row = await store.publishCampaign(persist);
  return toPublishResult(row, now, store, input.request_featured);
}

/**
 * PATCH /campaigns/:id/schedule — reschedule, (re)publish, or ARCHIVE a campaign
 * (owner only, SPEC §11). Ownership is asserted in code before the write; an
 * archived campaign is TERMINAL (read-only history) and cannot be re-opened. The
 * tracklist, visualizer, free-unlock window and goals are PRESERVED (re-supplied
 * to the atomic `publish_campaign`, which replaces them) — a schedule patch never
 * silently drops a campaign's songs. Effective status is never set by the client.
 */
export async function updateCampaignSchedule(
  artistId: string,
  campaignId: string,
  input: UpdateCampaignScheduleInput,
  now: Date = new Date(),
  store: CampaignStore = supabaseCampaignStore(),
): Promise<CampaignPublishResult> {
  const existing = await store.getCampaign(campaignId);
  if (!existing) throw AppError.notFound("Campaign not found");
  if (existing.artist_id !== artistId) {
    // Do not reveal another artist's campaign exists.
    throw AppError.notFound("Campaign not found");
  }
  if (existing.status === "archived") {
    throw AppError.conflict("An archived campaign is read-only and cannot be changed");
  }

  const nextStart = input.starts_at !== undefined ? input.starts_at : existing.starts_at;
  const nextEnd = input.ends_at !== undefined ? input.ends_at : existing.ends_at;
  assertWindowValid(nextStart, nextEnd);

  let status: PublishCampaignInput["status"];
  if (input.archive) {
    status = "archived";
  } else if (input.publish_mode) {
    status = storedStatusFor(input.publish_mode);
  } else {
    // Keep the stored lifecycle; a derived (scheduled/active/expired) column
    // collapses back to 'active' (the server re-derives on read + sweep).
    status = existing.status === "draft" ? "draft" : "active";
  }

  const [songs, goals] = await Promise.all([
    store.getCampaignSongs(campaignId),
    store.getCampaignGoals(campaignId),
  ]);
  const persist: PublishCampaignInput = {
    campaign_id: campaignId,
    artist_id: artistId,
    title: existing.title,
    description: existing.description,
    cover_asset_id: existing.cover_asset_id,
    starts_at: nextStart,
    ends_at: nextEnd,
    visualizer_mode: existing.visualizer_mode,
    visualizer_intensity: existing.visualizer_intensity,
    visualizer_palette: existing.visualizer_palette,
    free_unlock_starts_at: existing.free_unlock_starts_at,
    free_unlock_ends_at: existing.free_unlock_ends_at,
    status,
    songs: songs.map((s: CampaignSong) => ({
      song_id: s.song_id,
      position: s.position,
      free_unlock: s.free_unlock,
      visualizer_override: s.visualizer_override,
    })),
    goals: goals.map((g: CampaignGoal) => ({
      kind: g.kind,
      params: g.params,
      reward_badge: g.reward_badge,
    })),
    request_featured: false,
    featured_request_note: null,
  };
  const row = await store.publishCampaign(persist);
  return toPublishResult(row, now, store, true);
}

/**
 * POST /campaigns/:id/featured-request — the artist ASKS an admin to feature a
 * campaign (SPEC §11; approval, the only thing that flips `campaigns.featured`,
 * lives in the admin module). Ownership is asserted before the request is filed.
 */
export async function requestFeaturedPlacement(
  artistId: string,
  campaignId: string,
  note: string | null,
  store: CampaignStore = supabaseCampaignStore(),
): Promise<FeaturedPlacementRequest> {
  const existing = await store.getCampaign(campaignId);
  if (!existing || existing.artist_id !== artistId) {
    throw AppError.notFound("Campaign not found");
  }
  return store.requestFeatured(campaignId, artistId, note);
}

/**
 * GET /campaigns/:id/leaderboard — the campaign-scoped leaderboard (SPEC §11).
 * Visible for public (active/expired) campaigns; the owner may also view a
 * non-public campaign's board. Reuses the Phase-4 scoring across the campaign's
 * songs (see `leaderboard.ts`) — the scoring is NOT forked here.
 */
export async function getCampaignLeaderboard(
  campaignId: string,
  viewerArtistId: string | null,
  limit: number,
  cursor: string | null,
  now: Date = new Date(),
  store: CampaignStore = supabaseCampaignStore(),
  deps: CampaignLeaderboardDeps = defaultCampaignLeaderboardDeps(),
): Promise<LeaderboardResponse> {
  const row = await store.getCampaign(campaignId);
  if (!row || row.moderation_hidden) throw AppError.notFound("Campaign not found");
  const eff: CampaignStatus = effectiveStatus(row, now);
  const isOwner = viewerArtistId !== null && viewerArtistId === row.artist_id;
  if (!isOwner && !isCampaignPublic(eff)) {
    throw AppError.notFound("Campaign not found");
  }
  const songs = await store.getCampaignSongs(campaignId);
  const offset = decodeOffset(cursor);
  return buildCampaignLeaderboard(
    songs.map((s) => s.song_id),
    offset,
    limit,
    deps,
  );
}

/**
 * Persist the server-time-derived status for published campaigns whose window
 * crossed a boundary (SPEC §11 "no cron needed — computed on read + a sweep RPC").
 * Intended to be invoked by a lightweight scheduled trigger OR lazily; reads
 * already derive the live status, so this only keeps the stored column (which the
 * catalog/admin `where status = 'active'` filters read) in step. Build-agent seam.
 */
export async function sweepCampaignStatuses(
  now: Date = new Date(),
  store: CampaignStore = supabaseCampaignStore(),
): Promise<{ updated: number }> {
  return store.sweepStatuses(now);
}
