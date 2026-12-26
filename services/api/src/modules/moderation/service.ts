/**
 * Moderation service logic (SPEC §15). Pure functions over the `ModerationStore`
 * interface — no HTTP, no Supabase — so every rule here is unit-tested with an
 * in-memory fake. Handlers in `routes.ts` are thin adapters around these.
 */
import { AppError } from "@songmoney/shared";
import type {
  CreateReportRequest,
  ReportResponse,
  CreateTakedownRequest,
  TakedownResponse,
} from "@songmoney/contracts";
import type { ModerationStore } from "./store.js";
import type { BlockResponse, BlockListResponse, UnblockResponse } from "./schemas.js";
import { logger } from "../../logger.js";

/**
 * Record a content report (SPEC §15). The reporter is the authenticated
 * principal — never trusted from the body. Rejects reports against non-existent
 * targets, and dedupes: a reporter re-reporting the same target for the same
 * reason while a prior report is still open returns that existing report rather
 * than stacking duplicates (basic abuse resistance).
 */
export async function createReport(
  store: ModerationStore,
  reporterId: string,
  req: CreateReportRequest,
): Promise<ReportResponse> {
  const exists = await store.targetExists(req.target_type, req.target_id);
  if (!exists) {
    throw AppError.notFound(`Report target not found: ${req.target_type} ${req.target_id}`);
  }

  const existing = await store.findOpenReport(reporterId, req.target_type, req.target_id, req.reason);
  if (existing) {
    logger().info("moderation.report deduped", {
      reportId: existing.id,
      targetType: req.target_type,
    });
    return { report_id: existing.id, status: existing.status, created_at: existing.created_at };
  }

  const row = await store.insertReport({
    reporter_id: reporterId,
    target_type: req.target_type,
    target_id: req.target_id,
    reason: req.reason,
    details: req.details ?? null,
  });
  logger().info("moderation.report created", {
    reportId: row.id,
    targetType: req.target_type,
    reason: req.reason,
  });
  return { report_id: row.id, status: row.status, created_at: row.created_at };
}

/**
 * Record a copyright complaint / takedown request (SPEC §15). The full sworn
 * complaint is persisted for admin review; a checkbox alone does not establish
 * ownership (the schema requires `sworn_statement === true`, validated upstream).
 */
export async function createTakedown(
  store: ModerationStore,
  req: CreateTakedownRequest,
): Promise<TakedownResponse> {
  const exists = await store.songExists(req.song_id);
  if (!exists) {
    throw AppError.notFound(`Song not found: ${req.song_id}`);
  }

  const row = await store.insertTakedown({
    song_id: req.song_id,
    claimant_name: req.claimant_name,
    claimant_email: req.claimant_email,
    claimant_organization: req.claimant_organization ?? null,
    complaint_details: req.complaint_details,
    sworn_statement: true,
  });
  logger().info("moderation.takedown created", { requestId: row.id, songId: req.song_id });
  return { request_id: row.id, status: row.status, created_at: row.created_at };
}

/**
 * Block another user (SPEC §15 / App Store 1.2). Idempotent — re-blocking an
 * already-blocked user returns the existing block. Cannot block yourself.
 */
export async function blockUser(
  store: ModerationStore,
  blockerId: string,
  blockedUserId: string,
): Promise<BlockResponse> {
  if (blockerId === blockedUserId) {
    throw AppError.badRequest("You cannot block yourself");
  }
  const exists = await store.profileExists(blockedUserId);
  if (!exists) {
    throw AppError.notFound(`User not found: ${blockedUserId}`);
  }
  const row = await store.upsertBlock(blockerId, blockedUserId);
  logger().info("moderation.block created", { blockerId, blockedId: blockedUserId });
  return { blocked_user_id: row.blocked_id, created_at: row.created_at };
}

/** Unblock a user. Idempotent — unblocking someone not blocked reports removed:false. */
export async function unblockUser(
  store: ModerationStore,
  blockerId: string,
  blockedUserId: string,
): Promise<UnblockResponse> {
  const removed = await store.deleteBlock(blockerId, blockedUserId);
  logger().info("moderation.block removed", { blockerId, blockedId: blockedUserId, removed });
  return { removed };
}

/** List the caller's active blocks. */
export async function listBlocks(
  store: ModerationStore,
  blockerId: string,
): Promise<BlockListResponse> {
  const rows = await store.listBlocks(blockerId);
  return {
    blocks: rows.map((r) => ({ blocked_user_id: r.blocked_id, created_at: r.created_at })),
  };
}
