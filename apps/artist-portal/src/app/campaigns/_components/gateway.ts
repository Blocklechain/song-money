/**
 * PORTAL CAMPAIGNS — typed gateway over the campaigns-api (SPEC §11, §17).
 *
 * This is the ONE place the campaign screens talk to `services/api`. Every call
 * goes through the shared {@link ApiClient} and validates its response against
 * the canonical Zod schema from `@songmoney/contracts`, so a backend drift
 * surfaces here as a thrown error rather than a silently-wrong screen (SPEC §16:
 * the server is the sole authority; SPEC §24: never silently substitute mocks).
 *
 * The gateway is an interface so the maker/console render tests inject a fake
 * (exactly the `initialSession` test-seam pattern in lib/session.tsx) — the
 * PRODUCTION path is always {@link httpGateway}, which hits the real endpoints.
 * Nothing here fabricates a cross-folder call.
 */
import { z } from "zod";
import {
  AdvancedCampaignInput,
  CampaignDetail,
  CampaignListResponse,
  CampaignPublishResult,
  FeaturedPlacementRequest,
  PresignUploadResponse,
  QuickCampaignInput,
  SongStatus,
  VisualizerIntensity,
  VisualizerMode,
} from "@songmoney/contracts";
import type { ApiClient } from "@/lib/api";

/**
 * The subset of the artist's own song list (`GET /songs`) the campaign song
 * picker needs. `ListSongsResponse`/`SongSummary` are NOT yet exported from
 * `@songmoney/contracts` (they live in services/api/src/modules/songs/dto.ts —
 * see the module's own note and this agent's rootLevelNeeds), so we parse the
 * fields we use with a local, forgiving schema (unknown keys are ignored). When
 * those shapes are promoted to the contracts package, swap this for the import.
 */
export const PortalSong = z.object({
  song_id: z.string().uuid(),
  title: z.string(),
  status: SongStatus,
  duration_ms: z.number().int().nullable().default(null),
  visualizer_mode: VisualizerMode,
  visualizer_intensity: VisualizerIntensity,
  published_at: z.string().nullable().default(null),
});
export type PortalSong = z.infer<typeof PortalSong>;

export const PortalSongList = z.object({
  items: z.array(PortalSong),
  nextCursor: z.string().nullable(),
});
export type PortalSongList = z.infer<typeof PortalSongList>;

export interface CampaignsGateway {
  /**
   * The artist's PUBLISHED songs — the only songs a campaign may promote (the
   * server enforces owned+published via `assertSongsOwnedAndPublished`; we filter
   * the picker to match so the artist never selects an unpublishable track).
   */
  listPublishedSongs(): Promise<PortalSong[]>;
  /** The artist's own campaigns, any lifecycle (`GET /campaigns/mine`). */
  listMyCampaigns(cursor?: string | null): Promise<CampaignListResponse>;
  /** One campaign with its server-derived effective status (`GET /campaigns/:id`). */
  getCampaign(id: string): Promise<CampaignDetail>;
  /** Quick Campaign Maker (`POST /campaigns/quick`). */
  createQuick(input: QuickCampaignInput): Promise<CampaignPublishResult>;
  /** Advanced Console (`POST /campaigns/advanced`). */
  createAdvanced(input: AdvancedCampaignInput): Promise<CampaignPublishResult>;
  /** Reschedule / publish / archive (`PATCH /campaigns/:id/schedule`). */
  updateSchedule(
    id: string,
    input: { starts_at?: string | null; ends_at?: string | null; publish_mode?: "draft" | "publish"; archive?: boolean },
  ): Promise<CampaignPublishResult>;
  /** Ask an admin to feature a campaign (`POST /campaigns/:id/featured-request`). */
  requestFeatured(id: string, note: string | null): Promise<FeaturedPlacementRequest>;
  /**
   * Upload a campaign cover to R2 via the shared presign flow and return the
   * resulting `cover_asset_id`. Uses the real `POST /uploads/presign` (kind
   * `artwork`) then PUTs the bytes directly to storage (SPEC §15/§20 — the API
   * never proxies large uploads). Skips the PUT when storage reports a dedupe hit.
   */
  presignArtwork(file: File): Promise<string>;
}

/** The production gateway, bound to the signed-in session's bearer token. */
export function httpGateway(client: ApiClient): CampaignsGateway {
  return {
    async listPublishedSongs() {
      const res = await client.request("/songs", {
        method: "GET",
        query: { status: "published", limit: 100 },
        schema: PortalSongList,
      });
      return res.items;
    },

    listMyCampaigns(cursor) {
      return client.request("/campaigns/mine", {
        method: "GET",
        query: { limit: 50, cursor: cursor ?? undefined },
        schema: CampaignListResponse,
      });
    },

    getCampaign(id) {
      return client.request(`/campaigns/${id}`, { method: "GET", schema: CampaignDetail });
    },

    createQuick(input) {
      return client.request("/campaigns/quick", {
        method: "POST",
        body: input,
        schema: CampaignPublishResult,
      });
    },

    createAdvanced(input) {
      return client.request("/campaigns/advanced", {
        method: "POST",
        body: input,
        schema: CampaignPublishResult,
      });
    },

    updateSchedule(id, input) {
      return client.request(`/campaigns/${id}/schedule`, {
        method: "PATCH",
        body: input,
        schema: CampaignPublishResult,
      });
    },

    requestFeatured(id, note) {
      return client.request(`/campaigns/${id}/featured-request`, {
        method: "POST",
        body: { note },
        schema: FeaturedPlacementRequest,
      });
    },

    async presignArtwork(file) {
      const presign = await client.request("/uploads/presign", {
        method: "POST",
        body: {
          kind: "artwork",
          file_name: file.name,
          content_type: file.type || "application/octet-stream",
          size_bytes: file.size,
        },
        schema: PresignUploadResponse,
      });
      if (!presign.deduplicated) {
        const put = await fetch(presign.upload_url, {
          method: "PUT",
          headers: presign.required_headers,
          body: file,
        });
        if (!put.ok) {
          throw new Error(`Artwork upload failed (${put.status}). Try again or publish without a cover.`);
        }
      }
      return presign.asset_id;
    },
  };
}
