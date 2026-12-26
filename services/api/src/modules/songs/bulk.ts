/**
 * Bulk / super-upload (SPEC §10, §18). Many tracks published in one workflow,
 * using the SAME underlying pipeline as a single upload — this just groups the
 * jobs under one `upload_batches` row for overall-progress reporting. Resilient:
 * a per-item failure is recorded and skipped rather than aborting the batch.
 *
 * ENTITLEMENT: the $19.99 super-upload entitlement is purchased via Apple IAP,
 * which lands in Phase 3. Here the batch is governed purely by the artist's
 * available upload-token reservations (free signup grant). When a super_upload
 * entitlement row already exists the batch is tagged `super_upload`, else
 * `bulk`; both run identically.
 */
import { AppError } from "@songmoney/shared";
import type { BulkUploadRequest, BulkUploadResponse, BulkJobItem } from "@songmoney/contracts";
import { db } from "../../db.js";
import { logger } from "../../logger.js";
import { loadSuperUploadLimits } from "../uploads/limits.js";
import type { ArtistRow } from "../artist/repo.js";
import { assertCanReserve } from "./reservations.js";
import { createSong } from "./repo.js";

async function hasSuperUploadEntitlement(userId: string): Promise<boolean> {
  const { data, error } = await db()
    .from("purchase_entitlements")
    .select("id")
    .eq("user_id", userId)
    .eq("entitlement", "super_upload")
    .eq("active", true)
    .maybeSingle();
  if (error) throw AppError.internal(`entitlement read failed: ${error.message}`);
  return Boolean(data);
}

export async function createBulkUpload(
  userId: string,
  artist: ArtistRow,
  body: BulkUploadRequest,
  attribution: { ip: string | null; userAgent: string | null },
): Promise<BulkUploadResponse> {
  const limits = loadSuperUploadLimits();
  if (body.items.length > limits.maxTracks) {
    throw AppError.validation(`Batch exceeds max ${limits.maxTracks} tracks`, { count: body.items.length });
  }

  // Reserve one upload token per track up front (not consumed — SPEC §10).
  await assertCanReserve(userId, artist.id, body.items.length);

  const entitled = await hasSuperUploadEntitlement(userId);
  const batchKind = entitled ? "super_upload" : "bulk";

  const batchInsert = await db()
    .from("upload_batches")
    .insert({ artist_id: artist.id, kind: batchKind, total: body.items.length })
    .select("id, created_at")
    .single();
  if (batchInsert.error || !batchInsert.data) {
    throw AppError.internal(`upload_batches insert failed: ${batchInsert.error?.message ?? "no row"}`);
  }
  const batchId = batchInsert.data.id as string;

  const jobs: BulkJobItem[] = [];
  for (const item of body.items) {
    try {
      const created = await createSong({
        artist,
        title: item.title,
        genre: item.genre,
        masterAssetId: item.master_asset_id,
        artworkAssetId: item.artwork_asset_id,
        visualizer: body.shared_visualizer,
        rights: body.rights,
        batchId,
        attribution,
      });
      jobs.push({
        song_id: created.song_id,
        job_id: created.job_id,
        title: item.title,
        status: created.status,
        processing_state: created.processing_state,
      });
    } catch (e) {
      logger().warn("bulk item failed; skipped", {
        batchId,
        title: item.title,
        error: e instanceof Error ? e.message : String(e),
      });
    }
  }

  return {
    batch_id: batchId,
    accepted_count: jobs.length,
    jobs,
    created_at: batchInsert.data.created_at as string,
  };
}
