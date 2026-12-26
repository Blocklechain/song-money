/**
 * ARTIST CAMPAIGN domain contracts (SPEC §11, Phase 6). A campaign promotes a
 * single / EP / album / collection: an ordered tracklist, a schedule window,
 * campaign-wide visualizer defaults with optional per-song overrides, free-unlock
 * windows, goals (cosmetic/noncompetitive rewards) and a featured-placement
 * request (admin-curated, never auto-granted).
 *
 * SERVER IS THE SOLE AUTHORITY for campaign STATE: campaigns auto-activate and
 * auto-expire by SERVER time (SPEC §11). The effective status is therefore a
 * PURE, deterministic function of the stored lifecycle + the window + the server
 * clock — `campaignStatusFromServerTime` below. It is exported from the contracts
 * package (not just the server) so the Godot client and the Next.js portal/public
 * site show the same "active / scheduled / expired / time remaining" the server
 * computes, and never drift (SPEC §17 "the client consumes a mirrored contract").
 * The server persists the derived value for published rows via a sweep RPC so the
 * catalog/admin `where status = 'active'` filters stay correct without a cron.
 *
 * Additive: composes Uuid/IsoTimestamp from common and the existing visualizer
 * shapes (VisualizerMode/Intensity/Palette/Config). Redefines nothing. snake_case
 * fields mirror the DB (supabase/migrations/0001 + 0009) and the GDScript mirror.
 */
import { z } from "zod";
import { IsoTimestamp, Uuid } from "./common.js";
import {
  VisualizerIntensity,
  VisualizerMode,
  VisualizerPalette,
} from "./visualizer.js";

/* ========================================================================== *
 * Status (SPEC §11)
 * ========================================================================== */

/**
 * The five campaign states (SPEC §11). `draft` and `archived` are STORED
 * lifecycle states the owner/admin sets; `scheduled`/`active`/`expired` are
 * SERVER-TIME-DERIVED for a published campaign (see `campaignStatusFromServerTime`).
 * Mirrors the `campaigns.status` CHECK (0001 + the `archived` value added in 0009).
 */
export const CampaignStatus = z.enum([
  "draft", // being built; not yet published (private to owner)
  "scheduled", // published, window not started (now < starts_at)
  "active", // published, within the window (public, playable)
  "expired", // published, window ended (read-only history)
  "archived", // owner/admin retired it (terminal; read-only)
]);
export type CampaignStatus = z.infer<typeof CampaignStatus>;

/** The three published, time-derived states (the sweep RPC only ever sets these). */
export const DERIVED_CAMPAIGN_STATUSES = ["scheduled", "active", "expired"] as const;

/**
 * Pure, deterministic effective status from the stored lifecycle + window + the
 * SERVER clock (SPEC §11 "auto-activate/expire by server time"). Never trusts a
 * client clock. `draft` and `archived` are terminal/manual and pass through
 * unchanged; a published campaign derives scheduled → active → expired from its
 * window. A published campaign with no `starts_at` is active immediately; with no
 * `ends_at` it never auto-expires. Identical on client and server.
 */
export function campaignStatusFromServerTime(input: {
  status: CampaignStatus;
  starts_at: string | null;
  ends_at: string | null;
  now: Date;
}): CampaignStatus {
  if (input.status === "draft" || input.status === "archived") return input.status;
  const nowMs = input.now.getTime();
  const startMs = input.starts_at ? Date.parse(input.starts_at) : null;
  const endMs = input.ends_at ? Date.parse(input.ends_at) : null;
  if (startMs !== null && nowMs < startMs) return "scheduled";
  if (endMs !== null && nowMs >= endMs) return "expired";
  return "active";
}

/** True when the effective status is publicly visible (SPEC §11 + RLS in 0002). */
export function isCampaignPublic(status: CampaignStatus): boolean {
  return status === "active" || status === "expired";
}

/* ========================================================================== *
 * Visualizer defaults + per-song override (SPEC §11 Advanced Console)
 * ========================================================================== */

/**
 * Campaign-wide visualizer defaults. Every field is nullable so a campaign may
 * inherit the per-song defaults where it sets nothing (mirrors the nullable
 * `campaigns.visualizer_*` columns). Composes the existing visualizer enums.
 */
export const CampaignVisualizerDefaults = z.object({
  mode: VisualizerMode.nullable().default(null),
  intensity: VisualizerIntensity.nullable().default(null),
  palette: VisualizerPalette.nullable().default(null),
});
export type CampaignVisualizerDefaults = z.infer<typeof CampaignVisualizerDefaults>;

/**
 * A PER-SONG visualizer override inside a campaign (SPEC §11 "per-song visualizer
 * overrides"). A partial `VisualizerConfig`: any field left out inherits the
 * campaign default, then the song's own setting. Stored as
 * `campaign_songs.visualizer_override` jsonb (added in 0009).
 */
export const CampaignSongVisualizerOverride = z.object({
  mode: VisualizerMode.optional(),
  intensity: VisualizerIntensity.optional(),
  palette: VisualizerPalette.optional(),
});
export type CampaignSongVisualizerOverride = z.infer<typeof CampaignSongVisualizerOverride>;

/* ========================================================================== *
 * Free-unlock window (SPEC §11)
 * ========================================================================== */

/**
 * The window during which a campaign's flagged songs are free to unlock (SPEC
 * §11 "free-unlock windows"). Both bounds nullable: a null `starts_at` means the
 * window opens with the campaign, a null `ends_at` means it runs to the campaign
 * end. Mirrors `campaigns.free_unlock_starts_at` / `free_unlock_ends_at` (0009).
 */
export const FreeUnlockWindow = z.object({
  starts_at: IsoTimestamp.nullable().default(null),
  ends_at: IsoTimestamp.nullable().default(null),
});
export type FreeUnlockWindow = z.infer<typeof FreeUnlockWindow>;

/**
 * Pure: is the free-unlock window open at `now`? Only meaningful while the
 * campaign itself is active; callers gate on `campaignStatusFromServerTime` first.
 */
export function isFreeUnlockOpen(window: FreeUnlockWindow, now: Date): boolean {
  const nowMs = now.getTime();
  const startMs = window.starts_at ? Date.parse(window.starts_at) : null;
  const endMs = window.ends_at ? Date.parse(window.ends_at) : null;
  if (startMs !== null && nowMs < startMs) return false;
  if (endMs !== null && nowMs >= endMs) return false;
  return true;
}

/* ========================================================================== *
 * Campaign, songs, goals, participation (mirror the DB)
 * ========================================================================== */

/** The authoritative campaign record (mirrors `campaigns` + the 0009 columns). */
export const Campaign = z.object({
  id: Uuid,
  artist_id: Uuid,
  title: z.string().min(1).max(200),
  description: z.string().max(5000).nullable().default(null),
  cover_asset_id: Uuid.nullable().default(null),
  starts_at: IsoTimestamp.nullable().default(null),
  ends_at: IsoTimestamp.nullable().default(null),
  visualizer: CampaignVisualizerDefaults,
  free_unlock_window: FreeUnlockWindow,
  /** Admin-curated only (SPEC §11); artists REQUEST placement, never set this. */
  featured: z.boolean().default(false),
  /** Stored lifecycle; the EFFECTIVE status is derived (see helper above). */
  status: CampaignStatus,
  created_at: IsoTimestamp,
  updated_at: IsoTimestamp,
});
export type Campaign = z.infer<typeof Campaign>;

/** One song in a campaign's ordered tracklist (mirrors `campaign_songs` + 0009). */
export const CampaignSong = z.object({
  campaign_id: Uuid,
  song_id: Uuid,
  position: z.number().int().min(0),
  /** Eligible for free unlock during the campaign's free-unlock window. */
  free_unlock: z.boolean().default(false),
  visualizer_override: CampaignSongVisualizerOverride.nullable().default(null),
});
export type CampaignSong = z.infer<typeof CampaignSong>;

/**
 * A campaign goal (SPEC §11). Rewards are COSMETIC / noncompetitive only (a
 * profile badge) — never competitive advantage or spendable value (SPEC §9/§11).
 * Mirrors the `campaign_goals.kind` CHECK.
 */
export const CampaignGoalKind = z.enum([
  "complete_all", // complete all three difficulties of any one track
  "complete_every_track", // complete every track in the campaign
  "s_grade_any", // earn an S grade on any track
  "full_combo", // full-combo any track
  "finish_on_hard", // finish any track on Hard
]);
export type CampaignGoalKind = z.infer<typeof CampaignGoalKind>;

export const CampaignGoal = z.object({
  id: Uuid,
  campaign_id: Uuid,
  kind: CampaignGoalKind,
  /** Kind-specific params (e.g. a target track id); shape owned by the build agent. */
  params: z.record(z.unknown()).default({}),
  reward_badge: z.string().max(64).nullable().default(null),
});
export type CampaignGoal = z.infer<typeof CampaignGoal>;

/**
 * A player's participation / progress toward a campaign goal (mirrors
 * `campaign_participation`). SERVER-recorded from accepted gameplay — never
 * client-set. `progress` is a goal-kind-specific json snapshot.
 */
export const CampaignParticipation = z.object({
  id: Uuid,
  campaign_id: Uuid,
  user_id: Uuid,
  goal_id: Uuid.nullable().default(null),
  progress: z.record(z.unknown()).default({}),
  completed_at: IsoTimestamp.nullable().default(null),
  created_at: IsoTimestamp,
});
export type CampaignParticipation = z.infer<typeof CampaignParticipation>;

/* ========================================================================== *
 * Featured-placement request (SPEC §11 — admin-curated)
 * ========================================================================== */

/** The review state of a featured-placement request (admin decision). */
export const FeaturedPlacementStatus = z.enum(["pending", "approved", "rejected"]);
export type FeaturedPlacementStatus = z.infer<typeof FeaturedPlacementStatus>;

/**
 * An artist's REQUEST that a campaign be featured (SPEC §11). Featured placement
 * is admin-curated: approving a request is the only way `campaigns.featured`
 * becomes true. Mirrors `featured_placement_requests` (0009).
 */
export const FeaturedPlacementRequest = z.object({
  id: Uuid,
  campaign_id: Uuid,
  artist_id: Uuid,
  status: FeaturedPlacementStatus.default("pending"),
  /** Artist's pitch (optional); admin's decision note after review. */
  note: z.string().max(2000).nullable().default(null),
  decision_note: z.string().max(2000).nullable().default(null),
  requested_at: IsoTimestamp,
  decided_at: IsoTimestamp.nullable().default(null),
  decided_by: Uuid.nullable().default(null),
});
export type FeaturedPlacementRequest = z.infer<typeof FeaturedPlacementRequest>;
