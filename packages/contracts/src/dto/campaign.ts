/**
 * ARTIST CAMPAIGN endpoint DTOs (SPEC §11, Phase 6). The Quick Campaign Maker and
 * the Advanced Console inputs, the campaign read shapes the in-game campaign page
 * and the portal consume, publish/schedule results, and the featured-placement
 * request.
 *
 * SERVER IS THE SOLE AUTHORITY: there is NO request here that lets a client set a
 * campaign's effective `status`, its `featured` flag, or any participation total.
 * The owner submits a draft and asks to publish/schedule; the SERVER derives the
 * live status from the window on every read and persists it via the sweep RPC
 * (SPEC §11). `featured` only flips when an admin approves a placement request.
 *
 * Additive: composes the domain models in `../campaign.js`, `Uuid`,
 * `IsoTimestamp`, and the visualizer shapes. Redefines nothing.
 */
import { z } from "zod";
import { IsoTimestamp, Uuid, paginated } from "../common.js";
import {
  Campaign,
  CampaignGoal,
  CampaignGoalKind,
  CampaignSong,
  CampaignSongVisualizerOverride,
  CampaignStatus,
  CampaignVisualizerDefaults,
  FeaturedPlacementRequest,
  FreeUnlockWindow,
} from "../campaign.js";
import { VisualizerIntensity, VisualizerMode, VisualizerPalette } from "../visualizer.js";

/* ========================================================================== *
 * Inputs
 * ========================================================================== */

/** One tracklist entry in an advanced-console input (ordered). */
export const CampaignSongInput = z.object({
  song_id: Uuid,
  position: z.number().int().min(0),
  free_unlock: z.boolean().default(false),
  visualizer_override: CampaignSongVisualizerOverride.nullable().default(null),
});
export type CampaignSongInput = z.infer<typeof CampaignSongInput>;

/** A goal attached to a campaign (cosmetic/noncompetitive reward — SPEC §11). */
export const CampaignGoalInput = z.object({
  kind: CampaignGoalKind,
  params: z.record(z.unknown()).default({}),
  reward_badge: z.string().max(64).nullable().default(null),
});
export type CampaignGoalInput = z.infer<typeof CampaignGoalInput>;

/**
 * Whether to publish now or save as a scheduled/draft campaign. `draft` keeps it
 * private; `publish` makes it live (the server still derives scheduled vs active
 * from the window). The server NEVER accepts a raw effective status from a client.
 */
export const CampaignPublishMode = z.enum(["draft", "publish"]);
export type CampaignPublishMode = z.infer<typeof CampaignPublishMode>;

/**
 * QUICK Campaign Maker (SPEC §11): select songs → artwork → title → dates →
 * visualizer + palette → unlock policy → publish/schedule. A streamlined input;
 * `free_unlock_all` applies one unlock policy to every selected song.
 */
export const QuickCampaignInput = z.object({
  title: z.string().min(1).max(200),
  song_ids: z.array(Uuid).min(1).max(100),
  cover_asset_id: Uuid.nullable().default(null),
  starts_at: IsoTimestamp.nullable().default(null),
  ends_at: IsoTimestamp.nullable().default(null),
  visualizer_mode: VisualizerMode.nullable().default(null),
  visualizer_intensity: VisualizerIntensity.nullable().default(null),
  visualizer_palette: VisualizerPalette.nullable().default(null),
  /** Apply a free-unlock policy to all selected songs (SPEC §11). */
  free_unlock_all: z.boolean().default(false),
  free_unlock_window: FreeUnlockWindow.default({ starts_at: null, ends_at: null }),
  publish_mode: CampaignPublishMode.default("draft"),
});
export type QuickCampaignInput = z.infer<typeof QuickCampaignInput>;

/**
 * ADVANCED Console (SPEC §11): full control — description, ordered tracklist with
 * per-song overrides, campaign visualizer defaults, free-unlock window, goals,
 * and an optional featured-placement request submitted alongside publish.
 */
export const AdvancedCampaignInput = z.object({
  title: z.string().min(1).max(200),
  description: z.string().max(5000).nullable().default(null),
  cover_asset_id: Uuid.nullable().default(null),
  starts_at: IsoTimestamp.nullable().default(null),
  ends_at: IsoTimestamp.nullable().default(null),
  songs: z.array(CampaignSongInput).min(1).max(200),
  visualizer: CampaignVisualizerDefaults.default({ mode: null, intensity: null, palette: null }),
  free_unlock_window: FreeUnlockWindow.default({ starts_at: null, ends_at: null }),
  goals: z.array(CampaignGoalInput).max(20).default([]),
  /** Ask an admin to feature this campaign (never auto-granted — SPEC §11). */
  request_featured: z.boolean().default(false),
  featured_request_note: z.string().max(2000).nullable().default(null),
  publish_mode: CampaignPublishMode.default("draft"),
});
export type AdvancedCampaignInput = z.infer<typeof AdvancedCampaignInput>;

/** Patch the schedule window / lifecycle of an existing campaign (owner only). */
export const UpdateCampaignScheduleInput = z.object({
  starts_at: IsoTimestamp.nullable().optional(),
  ends_at: IsoTimestamp.nullable().optional(),
  publish_mode: CampaignPublishMode.optional(),
  /** Retire a campaign (terminal). Cannot un-archive (SPEC §11 read-only history). */
  archive: z.boolean().optional(),
});
export type UpdateCampaignScheduleInput = z.infer<typeof UpdateCampaignScheduleInput>;

/* ========================================================================== *
 * Read shapes
 * ========================================================================== */

/**
 * A fully-resolved campaign for the in-game campaign page + the portal: the
 * record with its EFFECTIVE server-derived status, the ordered tracklist, goals,
 * and (owner view) the featured-placement request. `effective_status` is what the
 * server computed at `server_time`; `status` is the stored lifecycle value.
 */
export const CampaignDetail = z.object({
  campaign: Campaign,
  effective_status: CampaignStatus,
  server_time: IsoTimestamp,
  songs: z.array(CampaignSong).default([]),
  goals: z.array(CampaignGoal).default([]),
  featured_request: FeaturedPlacementRequest.nullable().default(null),
});
export type CampaignDetail = z.infer<typeof CampaignDetail>;

/** A compact campaign row for lists (portal management + in-game discovery). */
export const CampaignSummary = z.object({
  id: Uuid,
  artist_id: Uuid,
  title: z.string(),
  cover_asset_id: Uuid.nullable().default(null),
  effective_status: CampaignStatus,
  featured: z.boolean().default(false),
  starts_at: IsoTimestamp.nullable().default(null),
  ends_at: IsoTimestamp.nullable().default(null),
  track_count: z.number().int().min(0).default(0),
});
export type CampaignSummary = z.infer<typeof CampaignSummary>;

/** Paginated list of campaign summaries. */
export const CampaignListResponse = paginated(CampaignSummary);
export type CampaignListResponse = z.infer<typeof CampaignListResponse>;

/** The result of a create / publish / schedule action. */
export const CampaignPublishResult = z.object({
  campaign: Campaign,
  effective_status: CampaignStatus,
  server_time: IsoTimestamp,
  featured_request: FeaturedPlacementRequest.nullable().default(null),
});
export type CampaignPublishResult = z.infer<typeof CampaignPublishResult>;

/* ========================================================================== *
 * Featured-placement request (artist submit / admin decide — SPEC §11)
 * ========================================================================== */

/** Artist's standalone featured-placement request for an existing campaign. */
export const FeaturedPlacementRequestInput = z.object({
  campaign_id: Uuid,
  note: z.string().max(2000).nullable().default(null),
});
export type FeaturedPlacementRequestInput = z.infer<typeof FeaturedPlacementRequestInput>;

/** Admin decision on a featured-placement request (admin module authority). */
export const FeaturedPlacementDecisionInput = z.object({
  request_id: Uuid,
  approve: z.boolean(),
  decision_note: z.string().max(2000).nullable().default(null),
});
export type FeaturedPlacementDecisionInput = z.infer<typeof FeaturedPlacementDecisionInput>;
