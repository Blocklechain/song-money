/**
 * Song discovery / catalog contracts (SPEC §8). The PUBLIC, published-song shape
 * players browse, search, sort, preview and unlock. Composes existing contract
 * enums (Difficulty, VisualizerMode/Config, ExternalLink) and the economy
 * UnlockSource — nothing is redefined here.
 *
 * Trending/popularity is intentionally exposed as a BOUNDED indicator derived
 * from legitimate engagement signals (unique players, recent plays, completion
 * rate — SPEC §8), never raw request counts, so ranking is not trivially gamed.
 */
import { z } from "zod";
import { ContentHash, IsoTimestamp, Uuid, paginated } from "../common.js";
import { Difficulty } from "../chart.js";
import { ExternalLink } from "../external-links.js";
import { UnlockSource } from "../entitlements.js";
import { VisualizerConfig, VisualizerMode } from "../visualizer.js";

/**
 * Query-string booleans arrive as the literal strings "true"/"false". Coerce
 * them strictly (unlike `z.coerce.boolean`, which treats "false" as truthy).
 */
const BoolParam = z
  .enum(["true", "false"])
  .transform((v) => v === "true");

/** Sort orders for the catalog (SPEC §8). Default is engagement-based trending. */
export const CatalogSort = z.enum([
  "trending", // composite engagement indicator (default)
  "newest", // most recently published first
  "most_played", // unique completed plays
  "popularity", // popularity indicator desc
  "title", // A→Z
  "artist", // artist display name A→Z
]);
export type CatalogSort = z.infer<typeof CatalogSort>;

/** Coarse popularity label derived from the composite score. */
export const PopularityTier = z.enum(["new", "rising", "popular", "hot"]);
export type PopularityTier = z.infer<typeof PopularityTier>;

/**
 * Bounded, non-gameable popularity indicator (SPEC §8). `score` is a 0–100
 * composite of legitimate signals; `unique_players` is the privacy-safe count
 * that feeds it. Raw request counts are never surfaced or ranked on.
 */
export const PopularityIndicator = z.object({
  tier: PopularityTier,
  score: z.number().int().min(0).max(100),
  unique_players: z.number().int().min(0),
});
export type PopularityIndicator = z.infer<typeof PopularityIndicator>;

/** A difficulty that is actually available (published chart) for a song. */
export const DifficultyAvailability = z.object({
  difficulty: Difficulty,
  chart_id: Uuid,
  chart_version: z.number().int().min(1),
  note_count: z.number().int().min(0),
  max_score: z.number().int().min(0),
  content_hash: ContentHash,
});
export type DifficultyAvailability = z.infer<typeof DifficultyAvailability>;

/** Minimal public reference to the artist behind a song (card + detail). */
export const CatalogArtistRef = z.object({
  artist_id: Uuid,
  display_name: z.string(),
});
export type CatalogArtistRef = z.infer<typeof CatalogArtistRef>;

/**
 * The caller's unlock status for a song (SPEC §8/§10). `unlocked` is false for
 * anonymous callers. `free_to_unlock` is true while an active free-unlock
 * campaign window covers the song (unlocking then costs no token).
 */
export const CatalogUnlockStatus = z.object({
  unlocked: z.boolean(),
  source: UnlockSource.nullable().default(null),
  free_to_unlock: z.boolean().default(false),
});
export type CatalogUnlockStatus = z.infer<typeof CatalogUnlockStatus>;

/**
 * A catalog card (SPEC §8 "song cards"): cover, title, artist, duration,
 * difficulty availability, unlock status, popularity, preview.
 */
export const CatalogSong = z.object({
  song_id: Uuid,
  title: z.string(),
  artist: CatalogArtistRef,
  genre: z.string().nullable().default(null),
  duration_ms: z.number().int().min(0).nullable().default(null),
  cover_url: z.string().nullable().default(null),
  preview_url: z.string().nullable().default(null),
  /** Difficulties with a current published chart, ascending (easy→hard). */
  difficulties: z.array(Difficulty),
  popularity: PopularityIndicator,
  unlock: CatalogUnlockStatus,
  visualizer_mode: VisualizerMode,
  published_at: IsoTimestamp.nullable().default(null),
});
export type CatalogSong = z.infer<typeof CatalogSong>;

/**
 * Full public detail for one published song (GET /catalog/:id). Adds per-chart
 * availability (for version binding), the full visualizer config, the artist's
 * public discovery links, and the song content hash.
 */
export const CatalogSongDetail = CatalogSong.extend({
  charts: z.array(DifficultyAvailability),
  visualizer: VisualizerConfig,
  external_links: z.array(ExternalLink),
  content_hash: ContentHash.nullable().default(null),
});
export type CatalogSongDetail = z.infer<typeof CatalogSongDetail>;

/**
 * GET /catalog query (SPEC §8 search / filter / sort / pagination). Parsed from
 * the query string, so numbers/booleans are coerced. `q` is a free-text match
 * over title + artist.
 */
export const CatalogQuery = z.object({
  q: z.string().trim().min(1).max(100).optional(),
  genre: z.string().max(60).optional(),
  difficulty: Difficulty.optional(),
  artist_id: Uuid.optional(),
  campaign_id: Uuid.optional(),
  free_to_unlock: BoolParam.optional(),
  /** Restrict to songs the authenticated caller has unlocked. */
  unlocked: BoolParam.optional(),
  sort: CatalogSort.default("trending"),
  limit: z.coerce.number().int().min(1).max(50).default(20),
  cursor: z.string().min(1).max(512).optional(),
});
export type CatalogQuery = z.infer<typeof CatalogQuery>;

/** GET /catalog — a page of cards + an opaque cursor (SPEC §20 pagination). */
export const CatalogListResponse = paginated(CatalogSong);
export type CatalogListResponse = z.infer<typeof CatalogListResponse>;

/**
 * GET /catalog/:id/preview — a short, streamable preview clip reference (SPEC
 * §8). The audio is always the artist's uploaded master-derived preview asset
 * (SPEC §13). `expires_at` is set when the URL is a time-limited signed URL;
 * null for a public CDN URL.
 */
export const SongPreviewResponse = z.object({
  song_id: Uuid,
  preview_url: z.string(),
  content_type: z.string().default("audio/mpeg"),
  duration_ms: z.number().int().min(0).nullable().default(null),
  expires_at: IsoTimestamp.nullable().default(null),
});
export type SongPreviewResponse = z.infer<typeof SongPreviewResponse>;
