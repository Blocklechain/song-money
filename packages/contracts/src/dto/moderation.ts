/**
 * Moderation DTOs (SPEC §15). Content reporting (any authenticated user) and
 * the copyright takedown intake. Admin review actions live behind the protected
 * admin surface; the Phase-1 contract covers intake + report shapes.
 */
import { z } from "zod";
import { Uuid, Email, IsoTimestamp } from "../common.js";

/** What a report targets. */
export const ReportTargetType = z.enum(["song", "artist", "campaign"]);
export type ReportTargetType = z.infer<typeof ReportTargetType>;

/** Report reason categories (SPEC §15). */
export const ReportReason = z.enum([
  "copyright",
  "inappropriate_content",
  "spam",
  "impersonation",
  "other",
]);
export type ReportReason = z.infer<typeof ReportReason>;

/** Lifecycle of a report / takedown. */
export const ModerationStatus = z.enum(["open", "under_review", "actioned", "dismissed"]);
export type ModerationStatus = z.infer<typeof ModerationStatus>;

/** POST /moderation/reports */
export const CreateReportRequest = z.object({
  target_type: ReportTargetType,
  target_id: Uuid,
  reason: ReportReason,
  details: z.string().max(2000).optional(),
});
export type CreateReportRequest = z.infer<typeof CreateReportRequest>;

/** POST /moderation/reports response. */
export const ReportResponse = z.object({
  report_id: Uuid,
  status: ModerationStatus,
  created_at: IsoTimestamp,
});
export type ReportResponse = z.infer<typeof ReportResponse>;

/**
 * POST /moderation/takedowns — copyright complaint intake (SPEC §15). Captures
 * the claimant's sworn details; a checkbox alone does not satisfy legal
 * requirements, so the full complaint is recorded for admin review.
 */
export const CreateTakedownRequest = z.object({
  song_id: Uuid,
  claimant_name: z.string().min(1).max(200),
  claimant_email: Email,
  /** Organization the claimant represents, if any. */
  claimant_organization: z.string().max(200).optional(),
  /** Description of the infringed work and the claim. */
  complaint_details: z.string().min(1).max(5000),
  /** Good-faith / accuracy / authority sworn statement. */
  sworn_statement: z.literal(true),
});
export type CreateTakedownRequest = z.infer<typeof CreateTakedownRequest>;

/** POST /moderation/takedowns response. */
export const TakedownResponse = z.object({
  request_id: Uuid,
  status: ModerationStatus,
  created_at: IsoTimestamp,
});
export type TakedownResponse = z.infer<typeof TakedownResponse>;

// ===========================================================================
// Phase-7 additions (SPEC §15). ADDITIVE — the Phase-1 shapes above are
// unchanged. The Phase-7 `reports` and `admin` build agents consume these.
// ===========================================================================

/**
 * Broader UGC report target kind (Phase-7). Superset of `ReportTargetType`
 * that adds `user` so a player can report another account (harassment,
 * impersonation). Migration 0010 extends `reports.target_type` to accept it.
 */
export const ReportKind = z.enum(["song", "campaign", "artist", "user"]);
export type ReportKind = z.infer<typeof ReportKind>;

/**
 * Report lifecycle status (Phase-7 alias of `ModerationStatus`). Named
 * `ReportStatus` per the Phase-7 contract; identical states.
 */
export const ReportStatus = ModerationStatus;
export type ReportStatus = z.infer<typeof ReportStatus>;

/**
 * POST /reports — file a content report over the broader `ReportKind`
 * (Phase-7 reporting surface). The reporter is taken from the authenticated
 * principal server-side, never the body.
 */
export const CreateReportInput = z.object({
  kind: ReportKind,
  target_id: Uuid,
  reason: ReportReason,
  details: z.string().max(2000).optional(),
});
export type CreateReportInput = z.infer<typeof CreateReportInput>;

/** POST /reports response. */
export const CreateReportResponse = z.object({
  report_id: Uuid,
  status: ReportStatus,
  created_at: IsoTimestamp,
});
export type CreateReportResponse = z.infer<typeof CreateReportResponse>;

/**
 * Enforcement action a moderator can apply when actioning a report or takedown
 * (Phase-7). Mirrors the enforcement verbs the `admin` module + migration 0010
 * `moderation_takedown` RPC implement; `dismiss`/`restore` are non-destructive.
 */
export const TakedownAction = z.enum([
  "unpublish_song",
  "remove_song",
  "unpublish_campaign",
  "suspend_artist",
  "block_user",
  "restore",
  "dismiss",
]);
export type TakedownAction = z.infer<typeof TakedownAction>;

/**
 * Admin decision on a report (routes live in the `admin` module — this shape is
 * the documented contract between the reports queue and the enforcement path).
 */
export const ReportDecision = z.object({
  /** New report status (typically `actioned` or `dismissed`). */
  status: ReportStatus,
  /** Enforcement to apply when actioning; omitted when dismissing. */
  action: TakedownAction.optional(),
  notes: z.string().max(2000).optional(),
});
export type ReportDecision = z.infer<typeof ReportDecision>;

/**
 * Phase-7 alias for the DMCA/copyright takedown intake. Identical to
 * `CreateTakedownRequest`; named `TakedownRequest` per the Phase-7 contract.
 */
export const TakedownRequest = CreateTakedownRequest;
export type TakedownRequest = z.infer<typeof TakedownRequest>;

/** Account suspension verb (Phase-7) — flips `artist_profiles.suspended`. */
export const SuspensionAction = z.enum(["suspend", "reinstate"]);
export type SuspensionAction = z.infer<typeof SuspensionAction>;
