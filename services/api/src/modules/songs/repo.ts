/**
 * Song creation + read persistence (SPEC §6, §15, §18). Creating a song from an
 * already-uploaded master records the mandatory rights attestation, moves the
 * master/artwork assets under the song, and enqueues the processing pipeline
 * at state `upload_completed` (the upload itself is already done).
 *
 * TRANSACTION NOTE: supabase-js issues one statement per call, so true
 * single-transaction atomicity would need a Postgres RPC (a migration this
 * module does not own — see rootLevelNeeds). Until then creation is ordered
 * with explicit compensation: on any failure after the song row exists, linked
 * assets are unlinked (preserving the uploaded bytes for retry) and the song +
 * its children are deleted, leaving no half-created song.
 */
import { AppError, int } from "@songmoney/shared";
import type { CreateSongResponse, ProcessingState, RightsAttestation, VisualizerConfig } from "@songmoney/contracts";
import { db } from "../../db.js";
import { logger } from "../../logger.js";
import { getStorage } from "../../storage/index.js";
import { replaceLinks } from "../external-links/repo.js";
import type { ArtistRow } from "../artist/repo.js";

const INITIAL_STATE: ProcessingState = "upload_completed";

interface AssetRow {
  id: string;
  song_id: string | null;
  artist_id: string;
  kind: string;
  storage_key: string;
  content_type: string;
  content_hash: string | null;
  uploaded: boolean;
}

export interface CreateSongInput {
  artist: ArtistRow;
  title: string;
  genre?: string | undefined;
  masterAssetId: string;
  artworkAssetId?: string | undefined;
  visualizer: VisualizerConfig;
  rights: RightsAttestation;
  externalLinks?: { provider: "spotify" | "soundcloud"; url: string }[] | undefined;
  batchId?: string | null;
  attribution: { ip: string | null; userAgent: string | null };
}

async function loadOwnedAsset(assetId: string, artistId: string, kind: "master" | "artwork"): Promise<AssetRow> {
  const { data, error } = await db()
    .from("song_assets")
    .select("id, song_id, artist_id, kind, storage_key, content_type, content_hash, uploaded")
    .eq("id", assetId)
    .maybeSingle();
  if (error) throw AppError.internal(`asset read failed: ${error.message}`);
  if (!data) throw AppError.notFound(`${kind} asset not found`);
  const row = data as AssetRow;
  if (row.artist_id !== artistId) throw AppError.forbidden(`${kind} asset belongs to another artist`);
  if (row.kind !== kind) throw AppError.badRequest(`asset ${assetId} is not a ${kind}`);
  if (row.song_id) throw AppError.conflict(`${kind} asset is already attached to a song`);
  return row;
}

/** Confirm the bytes are present in storage (HEAD) and the asset is uploaded. */
async function confirmUploaded(row: AssetRow, kind: "master" | "artwork"): Promise<number | null> {
  const stat = await getStorage().stat(row.storage_key);
  if (!stat.exists) {
    throw new AppError("unprocessable", `${kind} has not been uploaded yet`, { asset_id: row.id });
  }
  if (!row.uploaded) {
    await db().from("song_assets").update({ uploaded: true, size_bytes: stat.sizeBytes }).eq("id", row.id);
  }
  return stat.sizeBytes;
}

/**
 * Create one song + attestation + enqueued job. Reservation is checked by the
 * caller (reservations.ts); this function performs NO token ledger write — a
 * token is consumed only at publish (SPEC §10).
 */
export async function createSong(input: CreateSongInput): Promise<CreateSongResponse> {
  const { artist } = input;

  const master = await loadOwnedAsset(input.masterAssetId, artist.id, "master");
  await confirmUploaded(master, "master");

  let artwork: AssetRow | null = null;
  if (input.artworkAssetId) {
    artwork = await loadOwnedAsset(input.artworkAssetId, artist.id, "artwork");
    await confirmUploaded(artwork, "artwork");
  }

  // 1) song row
  const songInsert = await db()
    .from("songs")
    .insert({
      artist_id: artist.id,
      title: input.title,
      genre: input.genre ?? null,
      status: "processing",
      visualizer_mode: input.visualizer.mode,
      visualizer_intensity: input.visualizer.intensity,
      visualizer_palette: input.visualizer.palette,
      content_hash: master.content_hash,
    })
    .select("id, status, created_at")
    .single();
  if (songInsert.error || !songInsert.data) {
    throw AppError.internal(`song insert failed: ${songInsert.error?.message ?? "no row"}`);
  }
  const songId = songInsert.data.id as string;

  try {
    // 2) mandatory rights attestation (SPEC §15, pipeline step 4)
    const attInsert = await db()
      .from("song_rights_attestations")
      .insert({
        song_id: songId,
        artist_id: artist.id,
        owns_rights: input.rights.owns_rights,
        authorized_to_publish: input.rights.authorized_to_publish,
        accepts_terms: input.rights.accepts_terms,
        terms_version: input.rights.terms_version,
        ip_address: input.attribution.ip,
        user_agent: input.attribution.userAgent,
      });
    if (attInsert.error) throw AppError.internal(`attestation insert failed: ${attInsert.error.message}`);

    // 3) move assets under the song
    const assetIds = [master.id, ...(artwork ? [artwork.id] : [])];
    const link = await db().from("song_assets").update({ song_id: songId }).in("id", assetIds);
    if (link.error) throw AppError.internal(`asset link failed: ${link.error.message}`);

    // 4) enqueue the processing job (state machine entry point)
    const jobInsert = await db()
      .from("processing_jobs")
      .insert({
        song_id: songId,
        batch_id: input.batchId ?? null,
        state: INITIAL_STATE,
        attempts: 0,
        max_attempts: int("JOB_WORKER_MAX_ATTEMPTS", 3),
        retry_eligible: true,
      })
      .select("id")
      .single();
    if (jobInsert.error || !jobInsert.data) {
      throw AppError.internal(`job insert failed: ${jobInsert.error?.message ?? "no row"}`);
    }
    const jobId = jobInsert.data.id as string;

    // 5) seed the append-only history
    const hist = await db()
      .from("processing_job_history")
      .insert({ job_id: jobId, state: INITIAL_STATE, detail: "song created; enqueued for processing" });
    if (hist.error) throw AppError.internal(`job history insert failed: ${hist.error.message}`);

    // 6) optional external links (already validated by the caller)
    if (input.externalLinks?.length) {
      await replaceLinks("song", songId, input.externalLinks);
    }

    return {
      song_id: songId,
      job_id: jobId,
      status: "processing",
      processing_state: INITIAL_STATE,
      created_at: songInsert.data.created_at as string,
    };
  } catch (e) {
    await compensate(songId);
    throw e;
  }
}

/** Undo a half-created song: unlink assets (preserve bytes), then delete song. */
async function compensate(songId: string): Promise<void> {
  try {
    await db().from("song_assets").update({ song_id: null }).eq("song_id", songId);
    await db().from("songs").delete().eq("id", songId);
  } catch (e) {
    logger().error("song creation compensation failed", { songId, error: e });
  }
}
