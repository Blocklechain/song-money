/**
 * Processing status endpoints (SPEC §18). Clients POLL these — HTTP never stays
 * open during analysis. All reads are owner-scoped: a caller sees only jobs for
 * songs/batches their artist profile owns.
 *
 *   GET  /processing/:jobId          single-job status + transition history
 *   GET  /processing?batch_id=...     super-upload overall progress
 *   POST /processing/:jobId/retry     retry a failed, retry-eligible job
 */
import { Hono } from "hono";
import { z } from "zod";
import { AppError } from "@songmoney/shared";
import {
  processingStateProgress,
  type BatchJobStatus,
  type BatchProcessingStatusResponse,
  type JobFailureReason,
  type JobHistoryEntry,
  type ProcessingState,
  type ProcessingStatusResponse,
  type RetryJobResponse,
} from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, requireAuth } from "../../auth-middleware.js";
import { validate, validateQuery } from "../../validate.js";
import { db } from "../../db.js";
import { requireArtistForUser } from "../artist/repo.js";
import type { ArtistRow } from "../artist/repo.js";

const routes = new Hono<AppEnv>();

const JobIdParam = z.string().uuid("invalid job id");
const BatchQuery = z.object({ batch_id: z.string().uuid("invalid batch_id") });
const RETRY_ENTRY_STATE: ProcessingState = "upload_completed";

interface JobRow {
  id: string;
  song_id: string;
  batch_id: string | null;
  state: string;
  attempts: number;
  max_attempts: number;
  failure_reason: string | null;
  error_message: string | null;
  retry_eligible: boolean;
  updated_at: string;
}

const JOB_COLS =
  "id, song_id, batch_id, state, attempts, max_attempts, failure_reason, error_message, retry_eligible, updated_at";

/** Load a job and assert the caller's artist owns the song it processes. */
async function requireOwnedJob(artist: ArtistRow, jobId: string): Promise<JobRow> {
  const { data, error } = await db().from("processing_jobs").select(JOB_COLS).eq("id", jobId).maybeSingle();
  if (error) throw AppError.internal(`job read failed: ${error.message}`);
  if (!data) throw AppError.notFound("Job not found");
  const job = data as JobRow;
  const owner = await db().from("songs").select("artist_id").eq("id", job.song_id).maybeSingle();
  if (owner.error) throw AppError.internal(`job owner read failed: ${owner.error.message}`);
  if (!owner.data || owner.data.artist_id !== artist.id) throw AppError.notFound("Job not found");
  return job;
}

async function loadHistory(jobId: string): Promise<JobHistoryEntry[]> {
  const { data, error } = await db()
    .from("processing_job_history")
    .select("state, detail, at")
    .eq("job_id", jobId)
    .order("at", { ascending: true });
  if (error) throw AppError.internal(`job history read failed: ${error.message}`);
  return (data ?? []).map((r) => ({
    state: r.state as ProcessingState,
    at: r.at as string,
    detail: (r.detail as string | null) ?? null,
  }));
}

function toStatusDto(job: JobRow, history: JobHistoryEntry[]): ProcessingStatusResponse {
  return {
    job_id: job.id,
    song_id: job.song_id,
    batch_id: job.batch_id,
    state: job.state as ProcessingState,
    step: processingStateProgress(job.state as ProcessingState),
    total_steps: 15,
    attempts: job.attempts,
    max_attempts: job.max_attempts,
    retry_eligible: job.retry_eligible,
    failure_reason: (job.failure_reason as JobFailureReason | null) ?? null,
    error_message: job.error_message,
    history,
    updated_at: job.updated_at,
  };
}

/** GET /processing?batch_id=... — overall progress for a super-upload batch. */
routes.get("/", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const { batch_id } = validateQuery(c, BatchQuery);

  const batch = await db().from("upload_batches").select("id, artist_id, total").eq("id", batch_id).maybeSingle();
  if (batch.error) throw AppError.internal(`batch read failed: ${batch.error.message}`);
  if (!batch.data || batch.data.artist_id !== artist.id) throw AppError.notFound("Batch not found");

  const { data, error } = await db()
    .from("processing_jobs")
    .select("id, song_id, state, failure_reason")
    .eq("batch_id", batch_id);
  if (error) throw AppError.internal(`batch jobs read failed: ${error.message}`);
  const rows = (data ?? []) as Pick<JobRow, "id" | "song_id" | "state" | "failure_reason">[];

  // Titles for the per-track rows.
  const songIds = rows.map((r) => r.song_id);
  const titles = new Map<string, string>();
  if (songIds.length) {
    const songs = await db().from("songs").select("id, title, status").in("id", songIds);
    if (songs.error) throw AppError.internal(`batch songs read failed: ${songs.error.message}`);
    for (const s of songs.data ?? []) titles.set(s.id as string, s.title as string);
  }

  let published = 0;
  let failed = 0;
  const jobs: BatchJobStatus[] = rows.map((r) => {
    const state = r.state as ProcessingState;
    if (state === "published") published += 1;
    else if (state === "failed") failed += 1;
    const status: BatchJobStatus["status"] = state === "published" ? "published" : state === "failed" ? "failed" : "processing";
    return {
      song_id: r.song_id,
      job_id: r.id,
      title: titles.get(r.song_id) ?? "",
      status,
      state,
      step: processingStateProgress(state),
      failure_reason: (r.failure_reason as JobFailureReason | null) ?? null,
    };
  });

  const total = Math.max(batch.data.total as number, rows.length);
  const inProgress = rows.length - published - failed;
  const terminal = published + failed;
  const payload: BatchProcessingStatusResponse = {
    batch_id,
    total,
    published,
    failed,
    in_progress: inProgress,
    overall_progress: total > 0 ? terminal / total : 0,
    jobs,
    updated_at: new Date().toISOString(),
  };
  return c.json(payload);
});

/** GET /processing/:jobId */
routes.get("/:jobId", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const jobId = validate(JobIdParam, c.req.param("jobId"));
  const job = await requireOwnedJob(artist, jobId);
  const history = await loadHistory(jobId);
  return c.json(toStatusDto(job, history));
});

/** POST /processing/:jobId/retry */
routes.post("/:jobId/retry", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const jobId = validate(JobIdParam, c.req.param("jobId"));
  const job = await requireOwnedJob(artist, jobId);

  if (job.state !== "failed") throw AppError.conflict("Only a failed job can be retried");
  if (!job.retry_eligible) throw AppError.conflict("This job is not retry-eligible");

  const upd = await db()
    .from("processing_jobs")
    .update({
      state: RETRY_ENTRY_STATE,
      failure_reason: null,
      error_message: null,
      locked_by: null,
      locked_at: null,
    })
    .eq("id", jobId)
    .eq("state", "failed") // guard against a concurrent worker transition
    .select("id, attempts, state")
    .maybeSingle();
  if (upd.error) throw AppError.internal(`job retry update failed: ${upd.error.message}`);
  if (!upd.data) throw AppError.conflict("Job state changed; retry aborted");

  await db()
    .from("processing_job_history")
    .insert({ job_id: jobId, state: RETRY_ENTRY_STATE, detail: "manual retry requested" });

  // Keep the song out of a terminal 'failed' status so it is reprocessed.
  await db().from("songs").update({ status: "processing" }).eq("id", job.song_id).eq("status", "failed");

  const payload: RetryJobResponse = {
    job_id: upd.data.id as string,
    state: upd.data.state as ProcessingState,
    attempts: upd.data.attempts as number,
  };
  return c.json(payload);
});

export default routes;
