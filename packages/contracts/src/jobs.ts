/**
 * Upload processing pipeline state machine (SPEC §18). The 15 ordered states
 * plus the terminal `failed` state. This enum is mirrored exactly by the Python
 * chart-worker (chart_worker/schema.py) and backs the `processing_jobs` table.
 */
import { z } from "zod";
import { Uuid, IsoTimestamp } from "./common.js";

/**
 * Ordered processing states. The numeric order (1..15) is the canonical
 * progression; `failed` is terminal and off-sequence.
 */
export const ProcessingState = z.enum([
  "upload_initiated", // 1
  "upload_completed", // 2
  "file_validation", // 3
  "rights_attestation_recorded", // 4
  "metadata_extraction", // 5
  "audio_transcoding", // 6
  "preview_generation", // 7
  "audio_analysis", // 8
  "chart_easy", // 9
  "chart_medium", // 10
  "chart_hard", // 11
  "quality_validation", // 12
  "moderation_eligibility", // 13
  "ready_for_publication", // 14
  "published", // 15
  "failed", // terminal failure
]);
export type ProcessingState = z.infer<typeof ProcessingState>;

/** Canonical 1-based order of the happy-path states (excludes `failed`). */
export const PROCESSING_STATE_ORDER: readonly ProcessingState[] = [
  "upload_initiated",
  "upload_completed",
  "file_validation",
  "rights_attestation_recorded",
  "metadata_extraction",
  "audio_transcoding",
  "preview_generation",
  "audio_analysis",
  "chart_easy",
  "chart_medium",
  "chart_hard",
  "quality_validation",
  "moderation_eligibility",
  "ready_for_publication",
  "published",
] as const;

/** Terminal states — no further transitions. */
export const TERMINAL_PROCESSING_STATES: readonly ProcessingState[] = ["published", "failed"] as const;

/** 1-based pipeline step number for progress UI; `failed` → null. */
export function processingStateProgress(state: ProcessingState): number | null {
  const idx = PROCESSING_STATE_ORDER.indexOf(state);
  return idx === -1 ? null : idx + 1;
}

/** Stable failure reasons for the terminal `failed` state (SPEC §18). */
export const JobFailureReason = z.enum([
  "file_validation_failed",
  "unsupported_format",
  "metadata_extraction_failed",
  "transcode_failed",
  "preview_failed",
  "analysis_failed",
  "chart_generation_failed",
  "quality_validation_failed",
  "worker_timeout",
  "max_attempts_exceeded",
  "internal_error",
]);
export type JobFailureReason = z.infer<typeof JobFailureReason>;

/** One entry in a job's immutable transition history. */
export const JobHistoryEntry = z.object({
  state: ProcessingState,
  at: IsoTimestamp,
  /** Optional human/machine note (e.g. failure reason, worker id). */
  detail: z.string().max(2000).nullable().default(null),
});
export type JobHistoryEntry = z.infer<typeof JobHistoryEntry>;

/**
 * The durable job record backing `processing_jobs`. Claimed by workers with
 * `FOR UPDATE SKIP LOCKED` (SPEC §18, §20). Token protection: a token is only
 * consumed on reaching `published`, never on `failed` (SPEC §10).
 */
export const ProcessingJob = z.object({
  job_id: Uuid,
  song_id: Uuid,
  /** Set for bulk/super-upload batches (SPEC §10); null for single uploads. */
  batch_id: Uuid.nullable().default(null),
  state: ProcessingState,
  attempts: z.number().int().min(0),
  max_attempts: z.number().int().min(1),
  failure_reason: JobFailureReason.nullable().default(null),
  error_message: z.string().max(2000).nullable().default(null),
  /** Whether a failed job may be retried (SPEC §18). */
  retry_eligible: z.boolean().default(true),
  /** Lease fields for SKIP LOCKED recovery. */
  locked_by: z.string().max(128).nullable().default(null),
  locked_at: IsoTimestamp.nullable().default(null),
  history: z.array(JobHistoryEntry),
  created_at: IsoTimestamp,
  updated_at: IsoTimestamp,
});
export type ProcessingJob = z.infer<typeof ProcessingJob>;
