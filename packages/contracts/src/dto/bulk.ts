/**
 * Bulk / super-upload DTOs (SPEC §10, §18). The $19.99 super-upload entitlement
 * lets an artist publish a whole catalog in one workflow. Bulk uploads use the
 * SAME underlying pipeline as single uploads (SPEC §18); this just enqueues
 * many jobs under one batch with an overall progress indicator. Resumable,
 * retriable, recoverable. Limits are env-driven (see .env.example).
 */
import { z } from "zod";
import { Uuid, IsoTimestamp } from "../common.js";
import { VisualizerConfig } from "../visualizer.js";
import { RightsAttestation, SongStatus } from "./songs.js";
import { ProcessingState } from "../jobs.js";

/** One track within a bulk batch. */
export const BulkUploadItem = z.object({
  title: z.string().min(1).max(200),
  master_asset_id: Uuid,
  artwork_asset_id: Uuid.optional(),
  genre: z.string().max(60).optional(),
});
export type BulkUploadItem = z.infer<typeof BulkUploadItem>;

/** POST /songs/bulk — shared settings apply to every item (SPEC §10). */
export const BulkUploadRequest = z.object({
  items: z.array(BulkUploadItem).min(1),
  /** Shared visualizer settings applied to all tracks. */
  shared_visualizer: VisualizerConfig,
  /** One attestation covering the batch (SPEC §15). */
  rights: RightsAttestation,
});
export type BulkUploadRequest = z.infer<typeof BulkUploadRequest>;

/** Per-track status inside a batch response. */
export const BulkJobItem = z.object({
  song_id: Uuid,
  job_id: Uuid,
  title: z.string(),
  status: SongStatus,
  processing_state: ProcessingState,
});
export type BulkJobItem = z.infer<typeof BulkJobItem>;

/** POST /songs/bulk response. */
export const BulkUploadResponse = z.object({
  batch_id: Uuid,
  accepted_count: z.number().int().min(0),
  jobs: z.array(BulkJobItem),
  created_at: IsoTimestamp,
});
export type BulkUploadResponse = z.infer<typeof BulkUploadResponse>;
