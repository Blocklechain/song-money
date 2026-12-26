/**
 * Create-song DTOs (SPEC §6, §15, §18). Creating a song from an already
 * uploaded master asset enqueues the processing pipeline. A rights attestation
 * is mandatory and recorded immutably (SPEC §15; step 4 of the pipeline).
 */
import { z } from "zod";
import { Uuid, IsoTimestamp } from "../common.js";
import { VisualizerConfig } from "../visualizer.js";
import { ExternalLinkInput } from "../external-links.js";
import { ProcessingState } from "../jobs.js";

/**
 * Rights attestation (SPEC §15). A checkbox alone does not establish ownership;
 * we record the explicit confirmations, the accepted terms version, and
 * client attribution for the audit trail.
 */
export const RightsAttestation = z.object({
  owns_rights: z.literal(true),
  authorized_to_publish: z.literal(true),
  accepts_terms: z.literal(true),
  terms_version: z.string().min(1).max(32),
});
export type RightsAttestation = z.infer<typeof RightsAttestation>;

/** POST /songs */
export const CreateSongRequest = z.object({
  title: z.string().min(1).max(200),
  /** Uploaded master asset (from /uploads/presign, kind=master). */
  master_asset_id: Uuid,
  /** Optional uploaded artwork asset (kind=artwork). */
  artwork_asset_id: Uuid.optional(),
  /** Optional artist-entered genre. */
  genre: z.string().max(60).optional(),
  visualizer: VisualizerConfig,
  external_links: z.array(ExternalLinkInput).max(10).optional(),
  rights: RightsAttestation,
});
export type CreateSongRequest = z.infer<typeof CreateSongRequest>;

/** Song lifecycle status surfaced to the artist. */
export const SongStatus = z.enum(["processing", "ready", "published", "failed", "unpublished", "removed"]);
export type SongStatus = z.infer<typeof SongStatus>;

/** POST /songs response — the created song + its enqueued job. */
export const CreateSongResponse = z.object({
  song_id: Uuid,
  job_id: Uuid,
  status: SongStatus,
  /** Initial pipeline state (upload_completed). */
  processing_state: ProcessingState,
  created_at: IsoTimestamp,
});
export type CreateSongResponse = z.infer<typeof CreateSongResponse>;
