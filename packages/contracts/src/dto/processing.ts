/**
 * Processing status DTOs (SPEC §18). Clients poll these (HTTP never stays open
 * during analysis). Single-job status and batch (super-upload) overall status
 * with per-track breakdown.
 */
import { z } from "zod";
import { Uuid, IsoTimestamp } from "../common.js";
import {
  ProcessingState,
  JobFailureReason,
  JobHistoryEntry,
} from "../jobs.js";
import { SongStatus } from "./songs.js";

/** GET /processing/:jobId */
export const ProcessingStatusResponse = z.object({
  job_id: Uuid,
  song_id: Uuid,
  batch_id: Uuid.nullable(),
  state: ProcessingState,
  /** 1..15 along the happy path, or null when `failed`. */
  step: z.number().int().min(1).max(15).nullable(),
  total_steps: z.literal(15),
  attempts: z.number().int().min(0),
  max_attempts: z.number().int().min(1),
  retry_eligible: z.boolean(),
  failure_reason: JobFailureReason.nullable(),
  error_message: z.string().nullable(),
  history: z.array(JobHistoryEntry),
  updated_at: IsoTimestamp,
});
export type ProcessingStatusResponse = z.infer<typeof ProcessingStatusResponse>;

/** Per-track row in a batch status. */
export const BatchJobStatus = z.object({
  song_id: Uuid,
  job_id: Uuid,
  title: z.string(),
  status: SongStatus,
  state: ProcessingState,
  step: z.number().int().min(1).max(15).nullable(),
  failure_reason: JobFailureReason.nullable(),
});
export type BatchJobStatus = z.infer<typeof BatchJobStatus>;

/** GET /processing?batch_id=... — super-upload overall progress (SPEC §10). */
export const BatchProcessingStatusResponse = z.object({
  batch_id: Uuid,
  total: z.number().int().min(0),
  published: z.number().int().min(0),
  failed: z.number().int().min(0),
  in_progress: z.number().int().min(0),
  /** 0..1 overall completion for the progress indicator. */
  overall_progress: z.number().min(0).max(1),
  jobs: z.array(BatchJobStatus),
  updated_at: IsoTimestamp,
});
export type BatchProcessingStatusResponse = z.infer<typeof BatchProcessingStatusResponse>;

/** POST /processing/:jobId/retry — retry a failed, retry-eligible job (SPEC §18). */
export const RetryJobResponse = z.object({
  job_id: Uuid,
  state: ProcessingState,
  attempts: z.number().int().min(0),
});
export type RetryJobResponse = z.infer<typeof RetryJobResponse>;
