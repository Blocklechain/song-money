/**
 * Local response shapes for the artist-facing song read endpoints (GET /songs,
 * GET /songs/:id). These are NOT in `@songmoney/contracts` yet — they compose
 * existing contract enums (SongStatus, VisualizerMode/Intensity/Palette,
 * Difficulty, ProcessingState) without redefining any of them. They SHOULD be
 * promoted into `packages/contracts` when that package is next edited (noted in
 * the task's rootLevelNeeds), so the portal/game import them like every other
 * shape. Until then they live here to avoid editing a package outside this
 * module's ownership.
 */
import { z } from "zod";
import {
  Difficulty,
  IsoTimestamp,
  ProcessingState,
  SongStatus,
  Uuid,
  VisualizerIntensity,
  VisualizerMode,
  VisualizerPalette,
} from "@songmoney/contracts";

/** A chart that currently exists for a song (summary, no note payload). */
export const SongChartSummary = z.object({
  chart_id: Uuid,
  difficulty: Difficulty,
  chart_version: z.number().int().min(1),
  note_count: z.number().int().min(0),
  max_score: z.number().int().min(0),
  content_hash: z.string(),
});
export type SongChartSummary = z.infer<typeof SongChartSummary>;

/** One row in GET /songs. */
export const SongSummary = z.object({
  song_id: Uuid,
  title: z.string(),
  genre: z.string().nullable(),
  status: SongStatus,
  duration_ms: z.number().int().nullable(),
  visualizer_mode: VisualizerMode,
  visualizer_intensity: VisualizerIntensity,
  published_at: IsoTimestamp.nullable(),
  created_at: IsoTimestamp,
  updated_at: IsoTimestamp,
});
export type SongSummary = z.infer<typeof SongSummary>;

export const ListSongsResponse = z.object({
  items: z.array(SongSummary),
  nextCursor: z.string().nullable(),
});
export type ListSongsResponse = z.infer<typeof ListSongsResponse>;

/** Processing snapshot embedded in song detail. */
export const SongProcessingSnapshot = z.object({
  job_id: Uuid,
  state: ProcessingState,
  step: z.number().int().min(1).max(15).nullable(),
  attempts: z.number().int().min(0),
  retry_eligible: z.boolean(),
  updated_at: IsoTimestamp,
});
export type SongProcessingSnapshot = z.infer<typeof SongProcessingSnapshot>;

/** GET /songs/:id */
export const SongDetail = SongSummary.extend({
  visualizer_palette: VisualizerPalette,
  content_hash: z.string().nullable(),
  artwork_url: z.string().nullable(),
  charts: z.array(SongChartSummary),
  external_links: z.array(
    z.object({
      provider: z.string(),
      kind: z.string(),
      url: z.string(),
      resource_id: z.string().nullable(),
      enriched: z.boolean(),
    }),
  ),
  processing: SongProcessingSnapshot.nullable(),
});
export type SongDetail = z.infer<typeof SongDetail>;

export const SongDetailResponse = z.object({ song: SongDetail });
export type SongDetailResponse = z.infer<typeof SongDetailResponse>;

/** GET /songs query. */
export const ListSongsQuery = z.object({
  status: SongStatus.optional(),
  limit: z.coerce.number().int().min(1).max(100).default(20),
  cursor: z.string().min(1).max(512).optional(),
});
export type ListSongsQuery = z.infer<typeof ListSongsQuery>;
