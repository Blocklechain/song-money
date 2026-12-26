/**
 * Account service logic (SPEC §14 account deletion/export + §15 privacy & terms).
 * Pure functions over `AccountStore` — no HTTP, no Supabase, no storage (those
 * are behind the store interface), so every path is unit-testable with an
 * in-memory fake (see `service.test.ts`). The SERVER owns all state (SPEC §27);
 * clients only reflect what these functions return.
 *
 * Deletion retention policy (authoritative, mirrored by the `purge_account`
 * RPC): a purge ANONYMIZES PII + deletes personal gameplay/progression data but
 * RETAINS the append-only token ledger, purchase records and moderation history
 * against a tombstone profile. The grace-period request is filed here; the purge
 * itself runs out-of-band once `grace_until` elapses (sweeper rootLevelNeed).
 */
import { AppError } from "@songmoney/shared";
import type {
  AccountDeletionResponse,
  CreateAccountDeletionInput,
  DataExportResponse,
  AcceptTermsInput,
  TermsStatusResponse,
  PrivacyConsent,
  SetConsentInput,
  PolicyKind,
} from "@songmoney/contracts";
import type { AccountStore, DeletionRequestRow, DataExportRow, PrivacyConsentRow } from "./store.js";
import { accountConfig } from "./config.js";

// --- mappers (store row -> wire DTO) ----------------------------------------

function mapDeletion(row: DeletionRequestRow): AccountDeletionResponse {
  return {
    id: row.id,
    user_id: row.user_id,
    status: row.status,
    reason: row.reason,
    requested_at: row.requested_at,
    grace_until: row.grace_until,
    purged_at: row.purged_at,
    cancelled_at: row.cancelled_at,
  };
}

async function mapExport(store: AccountStore, row: DataExportRow): Promise<DataExportResponse> {
  const live = row.status === "ready" && row.storage_key !== null && !isExpired(row.expires_at);
  const download_url = live && row.storage_key ? await store.signExportUrl(row.storage_key) : null;
  return {
    id: row.id,
    user_id: row.user_id,
    // Reflect an elapsed download window honestly as `expired`.
    status: row.status === "ready" && isExpired(row.expires_at) ? "expired" : row.status,
    requested_at: row.requested_at,
    ready_at: row.ready_at,
    download_url,
    expires_at: row.expires_at,
  };
}

function isExpired(expiresAt: string | null): boolean {
  return expiresAt !== null && Date.parse(expiresAt) <= Date.now();
}

function mapConsent(row: PrivacyConsentRow): PrivacyConsent {
  return {
    id: row.id,
    user_id: row.user_id,
    consent_kind: row.consent_kind,
    granted: row.granted,
    updated_at: row.updated_at,
  };
}

// --- Account deletion -------------------------------------------------------

export async function requestDeletion(
  store: AccountStore,
  userId: string,
  input: CreateAccountDeletionInput,
): Promise<AccountDeletionResponse> {
  const username = await store.getProfileUsername(userId);
  if (username === null) throw AppError.notFound("Account not found");
  // Destructive action: the typed username must match (case-insensitively).
  if (username.toLowerCase() !== input.confirm_username.toLowerCase()) {
    throw AppError.badRequest("Username confirmation does not match");
  }
  const active = await store.getActiveDeletionRequest(userId);
  if (active) throw AppError.conflict("An account-deletion request is already in progress");

  const graceUntil = new Date(
    Date.now() + accountConfig().deletionGraceDays * 86_400_000,
  ).toISOString();
  const row = await store.insertDeletionRequest(userId, graceUntil, input.reason ?? null);
  return mapDeletion(row);
}

export async function getDeletion(
  store: AccountStore,
  userId: string,
): Promise<AccountDeletionResponse> {
  const row = await store.getLatestDeletionRequest(userId);
  if (!row) throw AppError.notFound("No account-deletion request");
  return mapDeletion(row);
}

export async function cancelDeletion(
  store: AccountStore,
  userId: string,
): Promise<AccountDeletionResponse> {
  const cancelled = await store.cancelDeletionRequest(userId);
  if (cancelled) return mapDeletion(cancelled);
  // Nothing was in the cancellable `grace_period` state — explain why.
  const latest = await store.getLatestDeletionRequest(userId);
  if (!latest) throw AppError.notFound("No account-deletion request");
  throw AppError.badRequest(`Cannot cancel a '${latest.status}' deletion request`);
}

// --- Data export ------------------------------------------------------------

export async function requestExport(
  store: AccountStore,
  userId: string,
): Promise<DataExportResponse> {
  const row = await store.insertExportRequest(userId);
  // Assemble the bundle now so the download is ready when the response returns.
  // At larger scale this hands off to a worker (rootLevelNeed); the request row
  // is the durable record either way.
  const finalized = await store.finalizeExport(row.id, userId);
  return mapExport(store, finalized);
}

export async function listExports(
  store: AccountStore,
  userId: string,
): Promise<{ items: DataExportResponse[] }> {
  const rows = await store.listExportRequests(userId);
  const items = await Promise.all(rows.map((r) => mapExport(store, r)));
  return { items };
}

// --- Policy / terms / consent ----------------------------------------------

export async function getTermsStatus(
  store: AccountStore,
  userId: string,
): Promise<TermsStatusResponse> {
  const [current, acceptances] = await Promise.all([
    store.currentPolicyVersions(),
    store.listAcceptances(userId),
  ]);
  const policies = current.map((pol) => {
    const forKind = acceptances.filter((a) => a.policy_kind === pol.kind);
    const acceptedCurrent = forKind.some((a) => a.policy_version === pol.version);
    // For display: the most-recently accepted version for this kind (if any).
    const latestAccepted = forKind[0]?.policy_version ?? null;
    return {
      kind: pol.kind,
      current_version: pol.version,
      accepted_version: acceptedCurrent ? pol.version : latestAccepted,
      accepted: acceptedCurrent,
    };
  });
  return { policies };
}

export async function acceptTerms(
  store: AccountStore,
  userId: string,
  input: AcceptTermsInput,
): Promise<TermsStatusResponse> {
  for (const { kind, version } of input.acceptances) {
    const policy = await store.getPolicyVersion(kind, version);
    if (!policy) {
      throw AppError.badRequest(`Unknown ${kind} policy version '${version}'`);
    }
    await store.insertAcceptance(userId, kind, version);
  }
  return getTermsStatus(store, userId);
}

export async function listConsents(
  store: AccountStore,
  userId: string,
): Promise<{ items: PrivacyConsent[] }> {
  const rows = await store.listConsents(userId);
  return { items: rows.map(mapConsent) };
}

export async function setConsent(
  store: AccountStore,
  userId: string,
  input: SetConsentInput,
): Promise<PrivacyConsent> {
  const row = await store.upsertConsent(userId, input.consent_kind, input.granted);
  return mapConsent(row);
}

// --- Terms gate (SPEC §15 — gate signup + first upload) ---------------------
// Reusable guard so other modules enforce the acceptance gate against the
// single server-owned record. The `songs` upload path should call
// `assertTermsAccepted` before accepting an upload (rootLevelNeed — see README).

/** The policy kinds the user has NOT accepted at their current version. */
export async function termsOutstanding(
  store: AccountStore,
  userId: string,
): Promise<PolicyKind[]> {
  const status = await getTermsStatus(store, userId);
  return status.policies.filter((p) => !p.accepted).map((p) => p.kind);
}

/** Throw 403 unless the caller has accepted every current policy version. */
export async function assertTermsAccepted(store: AccountStore, userId: string): Promise<void> {
  const outstanding = await termsOutstanding(store, userId);
  if (outstanding.length > 0) {
    throw AppError.forbidden(
      `You must accept the current ${outstanding.join(" & ")} policy before continuing`,
    );
  }
}

/**
 * Record acceptance of EVERY current policy version for a user (SPEC §15). The
 * server picks the versions (the current published ones) — the caller never
 * chooses a version. Idempotent (acceptances dedupe on (user, kind, version)).
 * Used by the signup gate so a brand-new account immediately satisfies the
 * upload terms gate. Returns the kinds recorded.
 */
export async function acceptCurrentPolicies(
  store: AccountStore,
  userId: string,
): Promise<PolicyKind[]> {
  const current = await store.currentPolicyVersions();
  for (const pol of current) {
    await store.insertAcceptance(userId, pol.kind, pol.version);
  }
  return current.map((p) => p.kind);
}
