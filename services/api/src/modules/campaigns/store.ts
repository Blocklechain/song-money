/**
 * CAMPAIGN data access (SPEC §11, §17). All DB IO behind the `CampaignStore` seam
 * so the service is unit-testable against an in-memory fake (no DB/cloud). The
 * API runs service-role (bypasses RLS) so ownership is asserted in code (as in
 * the artist module); the public reads here still filter to publicly-visible
 * campaigns so a stray call can't leak drafts.
 *
 * READS are implemented (the public campaign page + owner lists need them now).
 * WRITES (create / publish / schedule / sweep / featured-request) are atomic,
 * SERVER-authoritative operations that persist through the SECURITY DEFINER RPCs
 * in `supabase/migrations/0009_campaigns_analytics.sql`:
 *   - `publish_campaign(...)`        create/publish/schedule a campaign atomically
 *   - `sweep_campaign_statuses(now)` persist the derived status for published rows
 * These methods are typed stubs the campaigns-api build agent fills against those
 * RPCs (see README + docs/PHASE6_SEAMS.md). They are NOT wired to fake success.
 */
import { AppError } from "@songmoney/shared";
import type {
  Campaign,
  CampaignGoal,
  CampaignSong,
  FeaturedPlacementRequest,
} from "@songmoney/contracts";
import { db } from "../../db.js";
import { decodeOffset, nextOffsetCursor } from "./cursor.js";
import type { FreeUnlockCandidate } from "./free-unlock.js";

/**
 * PostgREST reports a SECURITY DEFINER RPC that has not been applied yet as
 * PGRST202 ("Could not find the function"). Surface that as an explicit, clear
 * message (the 0009 migration must be applied) rather than a raw driver error.
 */
function isMissingFunction(error: { code?: string; message?: string }): boolean {
  if (error?.code === "PGRST202") return true;
  const msg = (error?.message ?? "").toLowerCase();
  return msg.includes("could not find the function") || msg.includes("does not exist");
}

/** Columns selected for a campaign row (includes the 0009 free-unlock window). */
const CAMPAIGN_COLS =
  "id, artist_id, title, description, cover_asset_id, starts_at, ends_at, " +
  "visualizer_mode, visualizer_intensity, visualizer_palette, " +
  "free_unlock_starts_at, free_unlock_ends_at, featured, moderation_hidden, status, created_at, updated_at";

/** Raw `campaigns` row (snake_case, as Supabase returns it). */
export interface CampaignRow {
  id: string;
  artist_id: string;
  title: string;
  description: string | null;
  cover_asset_id: string | null;
  starts_at: string | null;
  ends_at: string | null;
  visualizer_mode: string | null;
  visualizer_intensity: string | null;
  visualizer_palette: unknown;
  free_unlock_starts_at: string | null;
  free_unlock_ends_at: string | null;
  featured: boolean;
  /** Moderation takedown flag (migration 0010): true → hidden from all non-admin reads. */
  moderation_hidden: boolean;
  status: string;
  created_at: string;
  updated_at: string;
}

/** Map a raw row to the `Campaign` contract (stored lifecycle `status`). */
export function rowToCampaign(row: CampaignRow): Campaign {
  return {
    id: row.id,
    artist_id: row.artist_id,
    title: row.title,
    description: row.description,
    cover_asset_id: row.cover_asset_id,
    starts_at: row.starts_at,
    ends_at: row.ends_at,
    visualizer: {
      mode: (row.visualizer_mode as Campaign["visualizer"]["mode"]) ?? null,
      intensity: (row.visualizer_intensity as Campaign["visualizer"]["intensity"]) ?? null,
      palette: (row.visualizer_palette as Campaign["visualizer"]["palette"]) ?? null,
    },
    free_unlock_window: {
      starts_at: row.free_unlock_starts_at,
      ends_at: row.free_unlock_ends_at,
    },
    featured: row.featured,
    status: row.status as Campaign["status"],
    created_at: row.created_at,
    updated_at: row.updated_at,
  };
}

/** Everything persisted by one atomic `publish_campaign` RPC call. */
export interface PublishCampaignInput {
  /** null → create a new campaign; set → update an existing owned campaign. */
  campaign_id: string | null;
  artist_id: string;
  title: string;
  description: string | null;
  cover_asset_id: string | null;
  starts_at: string | null;
  ends_at: string | null;
  visualizer_mode: string | null;
  visualizer_intensity: string | null;
  visualizer_palette: unknown;
  free_unlock_starts_at: string | null;
  free_unlock_ends_at: string | null;
  /** Stored lifecycle to persist: 'draft' or 'active' (published; server derives). */
  status: "draft" | "active" | "archived";
  songs: Array<{
    song_id: string;
    position: number;
    free_unlock: boolean;
    visualizer_override: unknown;
  }>;
  goals: Array<{ kind: string; params: Record<string, unknown>; reward_badge: string | null }>;
  /** When true, also insert a pending featured-placement request. */
  request_featured: boolean;
  featured_request_note: string | null;
}

export interface CampaignStore {
  /** Public, server-time-visible campaigns (active/expired), newest first. */
  listPublicCampaigns(limit: number, cursor: string | null): Promise<{ rows: CampaignRow[]; nextCursor: string | null }>;
  /** Every campaign owned by an artist (any lifecycle), newest first. */
  listArtistCampaigns(artistId: string, limit: number, cursor: string | null): Promise<{ rows: CampaignRow[]; nextCursor: string | null }>;
  /** One campaign row by id (null if none). Ownership/visibility gated by caller. */
  getCampaign(campaignId: string): Promise<CampaignRow | null>;
  /** Count of tracks in a campaign (for list summaries). */
  trackCount(campaignId: string): Promise<number>;
  /** The ordered tracklist of a campaign. */
  getCampaignSongs(campaignId: string): Promise<CampaignSong[]>;
  /** The goals attached to a campaign. */
  getCampaignGoals(campaignId: string): Promise<CampaignGoal[]>;
  /** The latest featured-placement request for a campaign (owner view). */
  getFeaturedRequest(campaignId: string): Promise<FeaturedPlacementRequest | null>;
  /**
   * The ids among `songIds` that `artistId` OWNS and has PUBLISHED (SPEC §11,
   * §16, §19) — the ownership + rights guard for a campaign's tracklist.
   */
  ownedPublishedSongIds(artistId: string, songIds: string[]): Promise<Set<string>>;
  /** Every campaign listing `songId`, with its free-unlock flag + windows (§11). */
  freeUnlockCandidatesForSong(songId: string): Promise<FreeUnlockCandidate[]>;

  /* ---- writes (atomic SECURITY DEFINER RPCs — build-agent seams) ---------- */

  /** Atomically create/publish/schedule a campaign (0009 `publish_campaign`). */
  publishCampaign(input: PublishCampaignInput): Promise<CampaignRow>;
  /** Persist the derived status for published rows whose window crossed (0009). */
  sweepStatuses(now: Date): Promise<{ updated: number }>;
  /** Insert a pending featured-placement request (artist asks; admin decides). */
  requestFeatured(campaignId: string, artistId: string, note: string | null): Promise<FeaturedPlacementRequest>;
}

export function supabaseCampaignStore(): CampaignStore {
  return {
    async listPublicCampaigns(limit, cursor) {
      const offset = decodeOffset(cursor);
      // Fetch one extra row to know whether a further page exists (SPEC §20).
      const { data, error } = await db()
        .from("campaigns")
        .select(CAMPAIGN_COLS)
        .in("status", ["active", "expired"])
        // Moderation takedown (SPEC §15, migration 0010): a hidden campaign must
        // never surface in public discovery.
        .eq("moderation_hidden", false)
        .order("created_at", { ascending: false })
        .order("id", { ascending: false })
        .range(offset, offset + limit);
      if (error) throw AppError.internal(`campaigns public list failed: ${error.message}`);
      const all = (data ?? []) as unknown as CampaignRow[];
      const rows = all.slice(0, limit);
      return { rows, nextCursor: nextOffsetCursor(offset, rows.length, all.length > limit) };
    },

    async listArtistCampaigns(artistId, limit, cursor) {
      const offset = decodeOffset(cursor);
      const { data, error } = await db()
        .from("campaigns")
        .select(CAMPAIGN_COLS)
        .eq("artist_id", artistId)
        .order("created_at", { ascending: false })
        .order("id", { ascending: false })
        .range(offset, offset + limit);
      if (error) throw AppError.internal(`campaigns artist list failed: ${error.message}`);
      const all = (data ?? []) as unknown as CampaignRow[];
      const rows = all.slice(0, limit);
      return { rows, nextCursor: nextOffsetCursor(offset, rows.length, all.length > limit) };
    },

    async getCampaign(campaignId) {
      const { data, error } = await db()
        .from("campaigns")
        .select(CAMPAIGN_COLS)
        .eq("id", campaignId)
        // Moderation takedown (SPEC §15, migration 0010): a hidden campaign is
        // invisible to every non-admin read path (detail, leaderboard, and the
        // owner schedule/featured writes that gate on this read). Admin tooling
        // uses its own store, which does not filter, so a restore is still possible.
        .eq("moderation_hidden", false)
        .maybeSingle();
      if (error) throw AppError.internal(`campaign read failed: ${error.message}`);
      return (data as CampaignRow | null) ?? null;
    },

    async trackCount(campaignId) {
      const { count, error } = await db()
        .from("campaign_songs")
        .select("song_id", { count: "exact", head: true })
        .eq("campaign_id", campaignId);
      if (error) throw AppError.internal(`campaign track count failed: ${error.message}`);
      return count ?? 0;
    },

    async getCampaignSongs(campaignId) {
      const { data, error } = await db()
        .from("campaign_songs")
        .select("campaign_id, song_id, position, free_unlock, visualizer_override")
        .eq("campaign_id", campaignId)
        .order("position", { ascending: true });
      if (error) throw AppError.internal(`campaign songs read failed: ${error.message}`);
      return (data ?? []).map((r) => ({
        campaign_id: r.campaign_id as string,
        song_id: r.song_id as string,
        position: r.position as number,
        free_unlock: Boolean(r.free_unlock),
        visualizer_override: (r.visualizer_override as CampaignSong["visualizer_override"]) ?? null,
      }));
    },

    async getCampaignGoals(campaignId) {
      const { data, error } = await db()
        .from("campaign_goals")
        .select("id, campaign_id, kind, params, reward_badge")
        .eq("campaign_id", campaignId);
      if (error) throw AppError.internal(`campaign goals read failed: ${error.message}`);
      return (data ?? []).map((r) => ({
        id: r.id as string,
        campaign_id: r.campaign_id as string,
        kind: r.kind as CampaignGoal["kind"],
        params: (r.params as Record<string, unknown>) ?? {},
        reward_badge: (r.reward_badge as string | null) ?? null,
      }));
    },

    async getFeaturedRequest(campaignId) {
      const { data, error } = await db()
        .from("featured_placement_requests")
        .select("id, campaign_id, artist_id, status, note, decision_note, requested_at, decided_at, decided_by")
        .eq("campaign_id", campaignId)
        .order("requested_at", { ascending: false })
        .limit(1)
        .maybeSingle();
      // The table arrives with 0009; until then a public read simply has none.
      if (error) return null;
      if (!data) return null;
      return {
        id: data.id as string,
        campaign_id: data.campaign_id as string,
        artist_id: data.artist_id as string,
        status: data.status as FeaturedPlacementRequest["status"],
        note: (data.note as string | null) ?? null,
        decision_note: (data.decision_note as string | null) ?? null,
        requested_at: data.requested_at as string,
        decided_at: (data.decided_at as string | null) ?? null,
        decided_by: (data.decided_by as string | null) ?? null,
      };
    },

    async ownedPublishedSongIds(artistId, songIds) {
      if (songIds.length === 0) return new Set<string>();
      const { data, error } = await db()
        .from("songs")
        .select("id")
        .eq("artist_id", artistId)
        .eq("status", "published")
        .in("id", [...new Set(songIds)]);
      if (error) throw AppError.internal(`campaign song ownership read failed: ${error.message}`);
      return new Set((data ?? []).map((r) => r.id as string));
    },

    async freeUnlockCandidatesForSong(songId) {
      // Only tracklist rows that FLAG the song free-unlock can grant one.
      const { data: links, error: linkErr } = await db()
        .from("campaign_songs")
        .select("campaign_id, free_unlock")
        .eq("song_id", songId)
        .eq("free_unlock", true);
      if (linkErr) throw AppError.internal(`free-unlock link read failed: ${linkErr.message}`);
      const rows = (links ?? []) as Array<{ campaign_id: string; free_unlock: boolean }>;
      if (rows.length === 0) return [];
      const ids = [...new Set(rows.map((r) => r.campaign_id))];
      const { data: camps, error: campErr } = await db()
        .from("campaigns")
        .select("id, status, starts_at, ends_at, free_unlock_starts_at, free_unlock_ends_at")
        .in("id", ids)
        // A moderation-hidden campaign must not grant a free unlock (takedown bypass).
        .eq("moderation_hidden", false);
      if (campErr) throw AppError.internal(`free-unlock campaigns read failed: ${campErr.message}`);
      const byId = new Map(
        (camps ?? []).map((c) => [c.id as string, c as Record<string, unknown>]),
      );
      const out: FreeUnlockCandidate[] = [];
      for (const link of rows) {
        const c = byId.get(link.campaign_id);
        if (!c) continue;
        out.push({
          campaign_id: link.campaign_id,
          free_unlock: true,
          status: c.status as string,
          starts_at: (c.starts_at as string | null) ?? null,
          ends_at: (c.ends_at as string | null) ?? null,
          free_unlock_starts_at: (c.free_unlock_starts_at as string | null) ?? null,
          free_unlock_ends_at: (c.free_unlock_ends_at as string | null) ?? null,
        });
      }
      return out;
    },

    async publishCampaign(input) {
      const { data, error } = await db().rpc("publish_campaign", {
        p_campaign_id: input.campaign_id,
        p_artist_id: input.artist_id,
        p_title: input.title,
        p_description: input.description,
        p_cover_asset_id: input.cover_asset_id,
        p_starts_at: input.starts_at,
        p_ends_at: input.ends_at,
        p_visualizer_mode: input.visualizer_mode,
        p_visualizer_intensity: input.visualizer_intensity,
        p_visualizer_palette: input.visualizer_palette ?? null,
        p_free_unlock_starts_at: input.free_unlock_starts_at,
        p_free_unlock_ends_at: input.free_unlock_ends_at,
        p_status: input.status,
        p_songs: input.songs,
        p_goals: input.goals,
        p_request_featured: input.request_featured,
        p_featured_request_note: input.featured_request_note,
      });
      if (error) {
        if (isMissingFunction(error)) {
          throw AppError.internal(
            "campaigns.publishCampaign: the publish_campaign RPC (migration 0009) has not been applied",
          );
        }
        // The RPC raises `campaign % not found for artist %` on an ownership miss.
        if (/not found for artist/i.test(error.message ?? "")) {
          throw AppError.notFound("Campaign not found");
        }
        throw AppError.internal(`campaign publish failed: ${error.message}`);
      }
      if (!data) throw AppError.internal("campaign publish returned no row");
      return data as unknown as CampaignRow;
    },

    async sweepStatuses(now) {
      const { data, error } = await db().rpc("sweep_campaign_statuses", {
        p_now: now.toISOString(),
      });
      if (error) {
        if (isMissingFunction(error)) {
          throw AppError.internal(
            "campaigns.sweepStatuses: the sweep_campaign_statuses RPC (migration 0009) has not been applied",
          );
        }
        throw AppError.internal(`campaign sweep failed: ${error.message}`);
      }
      const row = (data ?? {}) as { updated?: number };
      return { updated: Number(row.updated ?? 0) };
    },

    async requestFeatured(campaignId, artistId, note) {
      const { data, error } = await db()
        .from("featured_placement_requests")
        .insert({ campaign_id: campaignId, artist_id: artistId, note: note || null })
        .select("id, campaign_id, artist_id, status, note, decision_note, requested_at, decided_at, decided_by")
        .single();
      if (error) throw AppError.internal(`featured request insert failed: ${error.message}`);
      return {
        id: data.id as string,
        campaign_id: data.campaign_id as string,
        artist_id: data.artist_id as string,
        status: data.status as FeaturedPlacementRequest["status"],
        note: (data.note as string | null) ?? null,
        decision_note: (data.decision_note as string | null) ?? null,
        requested_at: data.requested_at as string,
        decided_at: (data.decided_at as string | null) ?? null,
        decided_by: (data.decided_by as string | null) ?? null,
      };
    },
  };
}
