/**
 * Account data access (SPEC §14 account lifecycle + §15 privacy/terms). Thin,
 * typed wrapper over the Supabase service-role client and the storage client,
 * for the account-privacy surface: deletion requests + the atomic purge RPC,
 * data-export requests + bundle assembly, policy/terms acceptance, and privacy
 * consent toggles.
 *
 * The service depends on the `AccountStore` INTERFACE, not on Supabase/storage
 * directly, so the service logic is unit-testable with an in-memory fake (see
 * `service.test.ts`) without a live database (SPEC §23, §24 — a working local
 * dev path; development adapters are clearly labelled, never silent mocks).
 *
 * Retention semantics live in SQL: `insertDeletionRequest`/`cancelDeletionRequest`
 * only move request state; the irreversible PII purge is the transactional
 * `purge_account(uuid)` RPC (migration 0010), invoked via `purgeAccount`.
 */
import { AppError } from "@songmoney/shared";
import type { PolicyKind, ConsentKind, DeletionStatus, DataExportStatus } from "@songmoney/contracts";
import { db } from "../../db.js";
import { getStorage } from "../../storage/index.js";
import { accountConfig } from "./config.js";

export interface DeletionRequestRow {
  id: string;
  user_id: string;
  status: DeletionStatus;
  reason: string | null;
  requested_at: string;
  grace_until: string;
  purged_at: string | null;
  cancelled_at: string | null;
}

export interface DataExportRow {
  id: string;
  user_id: string;
  status: DataExportStatus;
  requested_at: string;
  ready_at: string | null;
  storage_key: string | null;
  expires_at: string | null;
}

export interface PolicyVersionRow {
  kind: PolicyKind;
  version: string;
  effective_at: string;
  url: string | null;
  content_hash: string | null;
  summary: string | null;
}

export interface TermsAcceptanceRow {
  id: string;
  user_id: string;
  policy_kind: PolicyKind;
  policy_version: string;
  accepted_at: string;
}

export interface PrivacyConsentRow {
  id: string;
  user_id: string;
  consent_kind: ConsentKind;
  granted: boolean;
  updated_at: string;
}

export interface AccountStore {
  // --- deletion ---
  getProfileUsername(userId: string): Promise<string | null>;
  getActiveDeletionRequest(userId: string): Promise<DeletionRequestRow | null>;
  getLatestDeletionRequest(userId: string): Promise<DeletionRequestRow | null>;
  insertDeletionRequest(userId: string, graceUntil: string, reason: string | null): Promise<DeletionRequestRow>;
  cancelDeletionRequest(userId: string): Promise<DeletionRequestRow | null>;
  /** Invokes the `purge_account` RPC (atomic PII purge + ledger retention). */
  purgeAccount(userId: string): Promise<unknown>;

  // --- data export ---
  insertExportRequest(userId: string): Promise<DataExportRow>;
  listExportRequests(userId: string): Promise<DataExportRow[]>;
  /**
   * Assemble the user's data bundle, store it in the private bucket, and mark
   * the request `ready` (or `failed`). Returns the updated row. Idempotent per
   * request id (a second call rebuilds + re-stores under the same key).
   */
  finalizeExport(requestId: string, userId: string): Promise<DataExportRow>;
  /** A short-lived signed download URL for a ready export's stored bundle. */
  signExportUrl(storageKey: string): Promise<string | null>;

  // --- policy / terms / consent ---
  currentPolicyVersions(): Promise<PolicyVersionRow[]>;
  getPolicyVersion(kind: PolicyKind, version: string): Promise<PolicyVersionRow | null>;
  listAcceptances(userId: string): Promise<TermsAcceptanceRow[]>;
  insertAcceptance(userId: string, kind: PolicyKind, version: string): Promise<TermsAcceptanceRow>;
  listConsents(userId: string): Promise<PrivacyConsentRow[]>;
  upsertConsent(userId: string, kind: ConsentKind, granted: boolean): Promise<PrivacyConsentRow>;
}

function fail(context: string, error: { message: string } | null): never {
  throw AppError.internal(`account store: ${context}`, error ? { db: error.message } : null);
}

/** Storage-key layout for a user's data-export bundle (private, unguessable). */
function exportKey(userId: string, requestId: string): string {
  return `exports/${userId}/${requestId}.json`;
}

/**
 * Tables, keyed by `user_id`, whose rows belong to the user and are included in
 * a "download my data" bundle. This is the user-facing data-portability view —
 * it deliberately includes the retained ledger so the export is complete.
 */
const EXPORT_USER_TABLES = [
  "profiles",
  "artist_profiles",
  "terms_acceptances",
  "privacy_consents",
  "token_accounts",
  "token_transactions",
  "purchase_transactions",
  "purchase_entitlements",
  "player_progression",
  "player_progression_totals",
  "player_song_stars",
  "player_achievements",
  "challenge_progress",
  "campaign_participation",
  "player_song_unlocks",
] as const;

/** The column that scopes each export table to a user. */
const EXPORT_TABLE_KEY: Record<string, string> = {
  profiles: "id",
  artist_profiles: "user_id",
};

/** Supabase + storage backed implementation used at runtime. */
export function supabaseAccountStore(): AccountStore {
  return {
    async getProfileUsername(userId) {
      const { data, error } = await db()
        .from("profiles")
        .select("username_display")
        .eq("id", userId)
        .maybeSingle();
      if (error) fail("getProfileUsername", error);
      return (data as { username_display: string } | null)?.username_display ?? null;
    },

    async getActiveDeletionRequest(userId) {
      const { data, error } = await db()
        .from("account_deletion_requests")
        .select("*")
        .eq("user_id", userId)
        .in("status", ["grace_period", "purging"])
        .order("requested_at", { ascending: false })
        .limit(1)
        .maybeSingle();
      if (error) fail("getActiveDeletionRequest", error);
      return (data as DeletionRequestRow | null) ?? null;
    },

    async getLatestDeletionRequest(userId) {
      const { data, error } = await db()
        .from("account_deletion_requests")
        .select("*")
        .eq("user_id", userId)
        .order("requested_at", { ascending: false })
        .limit(1)
        .maybeSingle();
      if (error) fail("getLatestDeletionRequest", error);
      return (data as DeletionRequestRow | null) ?? null;
    },

    async insertDeletionRequest(userId, graceUntil, reason) {
      const { data, error } = await db()
        .from("account_deletion_requests")
        .insert({ user_id: userId, status: "grace_period", grace_until: graceUntil, reason })
        .select("*")
        .single();
      if (error || !data) {
        // Partial unique index violation => an active request already exists.
        if (error && /duplicate key|unique/i.test(error.message)) {
          throw AppError.conflict("An account-deletion request is already in progress");
        }
        fail("insertDeletionRequest", error);
      }
      return data as DeletionRequestRow;
    },

    async cancelDeletionRequest(userId) {
      const { data, error } = await db()
        .from("account_deletion_requests")
        .update({ status: "cancelled", cancelled_at: new Date().toISOString() })
        .eq("user_id", userId)
        .eq("status", "grace_period")
        .select("*")
        .maybeSingle();
      if (error) fail("cancelDeletionRequest", error);
      return (data as DeletionRequestRow | null) ?? null;
    },

    async purgeAccount(userId) {
      const { data, error } = await db().rpc("purge_account", { p_user_id: userId });
      if (error) fail("purgeAccount", error);
      return data;
    },

    async insertExportRequest(userId) {
      const { data, error } = await db()
        .from("data_export_requests")
        .insert({ user_id: userId, status: "requested" })
        .select("*")
        .single();
      if (error || !data) fail("insertExportRequest", error);
      return data as DataExportRow;
    },

    async listExportRequests(userId) {
      const { data, error } = await db()
        .from("data_export_requests")
        .select("*")
        .eq("user_id", userId)
        .order("requested_at", { ascending: false });
      if (error) fail("listExportRequests", error);
      return (data as DataExportRow[] | null) ?? [];
    },

    async finalizeExport(requestId, userId) {
      let bundle: Record<string, unknown>;
      try {
        const sections: Record<string, unknown> = {
          exported_at: new Date().toISOString(),
          user_id: userId,
          note: "song.money Rhythm data export. Includes the retained token ledger and purchase records.",
        };
        for (const table of EXPORT_USER_TABLES) {
          const keyCol = EXPORT_TABLE_KEY[table] ?? "user_id";
          const { data, error } = await db().from(table).select("*").eq(keyCol, userId);
          if (error) fail(`finalizeExport:${table}`, error);
          sections[table] = data ?? [];
        }
        bundle = sections;
      } catch (e) {
        await db()
          .from("data_export_requests")
          .update({ status: "failed", error: (e as Error).message.slice(0, 2000) })
          .eq("id", requestId);
        throw e;
      }

      const key = exportKey(userId, requestId);
      await getStorage().putObject(key, JSON.stringify(bundle, null, 2), "application/json");

      const ttlHours = accountConfig().exportTtlHours;
      const now = new Date();
      const expiresAt = new Date(now.getTime() + ttlHours * 3_600_000).toISOString();

      const { data, error } = await db()
        .from("data_export_requests")
        .update({
          status: "ready",
          ready_at: now.toISOString(),
          storage_key: key,
          expires_at: expiresAt,
          error: null,
        })
        .eq("id", requestId)
        .select("*")
        .single();
      if (error || !data) fail("finalizeExport:update", error);
      return data as DataExportRow;
    },

    async signExportUrl(storageKey) {
      const ttlSeconds = accountConfig().exportTtlHours * 3600;
      const { url } = await getStorage().presignGet({
        key: storageKey,
        expiresInSeconds: ttlSeconds,
        responseContentType: "application/json",
      });
      return url;
    },

    async currentPolicyVersions() {
      // The current version per kind = the latest `effective_at` not in the
      // future. One query, reduced per kind (cheap at the policy table's scale).
      const { data, error } = await db()
        .from("policy_versions")
        .select("*")
        .lte("effective_at", new Date().toISOString())
        .order("effective_at", { ascending: false });
      if (error) fail("currentPolicyVersions", error);
      const rows = (data as PolicyVersionRow[] | null) ?? [];
      const current = new Map<PolicyKind, PolicyVersionRow>();
      for (const row of rows) if (!current.has(row.kind)) current.set(row.kind, row);
      return [...current.values()];
    },

    async getPolicyVersion(kind, version) {
      const { data, error } = await db()
        .from("policy_versions")
        .select("*")
        .eq("kind", kind)
        .eq("version", version)
        .maybeSingle();
      if (error) fail("getPolicyVersion", error);
      return (data as PolicyVersionRow | null) ?? null;
    },

    async listAcceptances(userId) {
      const { data, error } = await db()
        .from("terms_acceptances")
        .select("*")
        .eq("user_id", userId)
        .order("accepted_at", { ascending: false });
      if (error) fail("listAcceptances", error);
      return (data as TermsAcceptanceRow[] | null) ?? [];
    },

    async insertAcceptance(userId, kind, version) {
      // Idempotent: unique (user, kind, version). On conflict, read the row back.
      const { data, error } = await db()
        .from("terms_acceptances")
        .upsert(
          { user_id: userId, policy_kind: kind, policy_version: version },
          { onConflict: "user_id,policy_kind,policy_version", ignoreDuplicates: true },
        )
        .select("*")
        .maybeSingle();
      if (error) fail("insertAcceptance", error);
      if (data) return data as TermsAcceptanceRow;
      const { data: existing, error: readErr } = await db()
        .from("terms_acceptances")
        .select("*")
        .eq("user_id", userId)
        .eq("policy_kind", kind)
        .eq("policy_version", version)
        .single();
      if (readErr || !existing) fail("insertAcceptance read-back", readErr);
      return existing as TermsAcceptanceRow;
    },

    async listConsents(userId) {
      const { data, error } = await db()
        .from("privacy_consents")
        .select("*")
        .eq("user_id", userId)
        .order("consent_kind", { ascending: true });
      if (error) fail("listConsents", error);
      return (data as PrivacyConsentRow[] | null) ?? [];
    },

    async upsertConsent(userId, kind, granted) {
      const { data, error } = await db()
        .from("privacy_consents")
        .upsert(
          { user_id: userId, consent_kind: kind, granted },
          { onConflict: "user_id,consent_kind" },
        )
        .select("*")
        .single();
      if (error || !data) fail("upsertConsent", error);
      return data as PrivacyConsentRow;
    },
  };
}
