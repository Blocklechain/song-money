/**
 * Account lifecycle DTOs (Phase-7, SPEC §14 account deletion + App Store
 * account-deletion requirement, §15). Self-service account DELETION (with a
 * grace period before an irreversible purge) and DATA EXPORT (GDPR/CCPA-style
 * "download my data").
 *
 * RETENTION SEMANTICS (authoritative; mirrored by migration 0010
 * `public.purge_account`): deletion ERASES personally identifying information
 * and the player's personal gameplay/progression data, but RETAINS the records
 * a business is legally obliged to keep — the append-only token/transaction
 * ledger (`token_transactions`), purchase records (`purchase_transactions`),
 * and the moderation history (`moderation_actions`). Those retained rows keep
 * referencing an ANONYMIZED tombstone profile (the account row is not dropped,
 * because the append-only ledger forbids deleting rows that reference it).
 *
 * The SERVER is the sole authority over deletion/export state (§27); the client
 * only reflects these shapes.
 */
import { z } from "zod";
import { Uuid, IsoTimestamp, Username } from "../common.js";

// --- Account deletion -------------------------------------------------------

/**
 * Lifecycle of an account-deletion request.
 *   grace_period — requested; recoverable until `grace_until` (user may cancel)
 *   purging      — grace elapsed; the irreversible purge is running
 *   purged       — PII erased; retained ledgers anonymized (terminal)
 *   cancelled    — the user (or support) cancelled within the grace window
 */
export const DeletionStatus = z.enum(["grace_period", "purging", "purged", "cancelled"]);
export type DeletionStatus = z.infer<typeof DeletionStatus>;

/** A row in `public.account_deletion_requests` (server-owned state). */
export const AccountDeletionRequest = z.object({
  id: Uuid,
  user_id: Uuid,
  status: DeletionStatus,
  reason: z.string().max(1000).nullable(),
  /** When the request was filed. */
  requested_at: IsoTimestamp,
  /** The purge runs no earlier than this; the user may cancel until then. */
  grace_until: IsoTimestamp,
  /** Set once the purge has completed. */
  purged_at: IsoTimestamp.nullable(),
  /** Set if cancelled within the grace window. */
  cancelled_at: IsoTimestamp.nullable(),
});
export type AccountDeletionRequest = z.infer<typeof AccountDeletionRequest>;

/**
 * POST /account/deletion — request account deletion. The username must be typed
 * back as an explicit, unambiguous confirmation gate (a destructive action).
 */
export const CreateAccountDeletionInput = z.object({
  confirm_username: Username,
  reason: z.string().max(1000).optional(),
});
export type CreateAccountDeletionInput = z.infer<typeof CreateAccountDeletionInput>;

/** Response for the deletion endpoints — the current request record. */
export const AccountDeletionResponse = AccountDeletionRequest;
export type AccountDeletionResponse = z.infer<typeof AccountDeletionResponse>;

// --- Data export (download my data) -----------------------------------------

/**
 * Lifecycle of a data-export request.
 *   requested  — queued; the export bundle is being assembled
 *   processing — worker is building the bundle
 *   ready      — a time-limited download is available at `download_url`
 *   expired    — the download window elapsed; re-request to regenerate
 *   failed     — assembly failed; retry eligible
 */
export const DataExportStatus = z.enum(["requested", "processing", "ready", "expired", "failed"]);
export type DataExportStatus = z.infer<typeof DataExportStatus>;

/** A row in `public.data_export_requests` (server-owned state). */
export const DataExportRequest = z.object({
  id: Uuid,
  user_id: Uuid,
  status: DataExportStatus,
  requested_at: IsoTimestamp,
  /** Set once the bundle is ready. */
  ready_at: IsoTimestamp.nullable(),
  /**
   * A short-lived signed URL to the export bundle in R2 (never a public object).
   * Null until `ready`, and after `expired`.
   */
  download_url: z.string().url().max(2048).nullable(),
  /** When `download_url` stops working. */
  expires_at: IsoTimestamp.nullable(),
});
export type DataExportRequest = z.infer<typeof DataExportRequest>;

/** POST /account/export — request a data export (no body fields required). */
export const CreateDataExportInput = z.object({}).strict();
export type CreateDataExportInput = z.infer<typeof CreateDataExportInput>;

/** Response for the export endpoints — the current request record. */
export const DataExportResponse = DataExportRequest;
export type DataExportResponse = z.infer<typeof DataExportResponse>;
