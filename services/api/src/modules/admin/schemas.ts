/**
 * Local request schemas for the protected admin surface (SPEC §15).
 *
 * NOTE (ROOT NEED): `packages/contracts` does not yet define admin DTOs. These
 * are defined locally so the module is self-contained; they should be PROMOTED
 * into `@songmoney/contracts` by the contracts owner (SPEC §17, §22). Listed in
 * rootLevelNeeds — this module does not modify the shared package. Enum values
 * (ModerationStatus) ARE imported from contracts so they never drift.
 */
import { z } from "zod";
import { ModerationStatus } from "@songmoney/contracts";

/** Admin list/filter query. `limit`/`cursor` arrive as query-string values. */
export const AdminListQuery = z.object({
  status: ModerationStatus.optional(),
  limit: z.coerce.number().int().min(1).max(100).default(20),
  cursor: z.string().min(1).max(512).optional(),
});
export type AdminListQuery = z.infer<typeof AdminListQuery>;

/** Query for the moderation-history listing (optionally scoped to a target). */
export const ActionLogQuery = z.object({
  target_id: z.string().uuid().optional(),
  limit: z.coerce.number().int().min(1).max(100).default(50),
  cursor: z.string().min(1).max(512).optional(),
});
export type ActionLogQuery = z.infer<typeof ActionLogQuery>;

/** Optional free-text note accompanying an enforcement action. */
export const ActionNote = z.object({
  notes: z.string().max(2000).optional(),
});
export type ActionNote = z.infer<typeof ActionNote>;

/** Resolve a report: move it to a terminal/review status (with optional note). */
export const ReviewReportRequest = z.object({
  status: ModerationStatus,
  notes: z.string().max(2000).optional(),
});
export type ReviewReportRequest = z.infer<typeof ReviewReportRequest>;

/** Decide a takedown request: update its status (with optional note). */
export const TakedownDecisionRequest = z.object({
  status: ModerationStatus,
  notes: z.string().max(2000).optional(),
});
export type TakedownDecisionRequest = z.infer<typeof TakedownDecisionRequest>;
