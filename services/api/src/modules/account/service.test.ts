/**
 * Account service tests (SPEC §14 deletion/export + §15 privacy/terms; §23 unit
 * tests). Pure unit tests over an in-memory `AccountStore` fake — no network, no
 * Supabase, no storage. Run with:
 *   cd services/api && npx vitest run src/modules/account/service.test.ts
 *
 * The `FakeAccountStore.purgeAccount` deliberately MODELS the migration-0010
 * `purge_account` RPC contract (anonymize PII + delete personal data; RETAIN the
 * append-only ledger + moderation history against a tombstone) so the deletion
 * retention policy is proven here against the fake store. A real-Postgres check
 * of the actual RPC lives in `tests/test_account_purge.py` (runs when a DB is
 * configured).
 */
import { test, beforeEach } from "vitest";
import assert from "node:assert/strict";
import type { AppError } from "@songmoney/shared";
import type {
  AccountStore,
  DeletionRequestRow,
  DataExportRow,
  PolicyVersionRow,
  TermsAcceptanceRow,
  PrivacyConsentRow,
} from "./store.js";
import * as svc from "./service.js";
import { setAccountConfig } from "./config.js";

let seq = 0;
const uuid = () => `00000000-0000-4000-8000-${String(++seq).padStart(12, "0")}`;
const now = () => new Date().toISOString();

/** The "tables" a purge touches, so the retention contract is observable. */
interface SimTables {
  // PII / personal (must be anonymized or deleted by a purge)
  gameplay_sessions: Array<{ id: string; user_id: string }>;
  player_progression: Array<{ user_id: string }>;
  player_achievements: Array<{ user_id: string }>;
  passkeys: Array<{ user_id: string }>;
  // Retained (legally) — must survive a purge, re-pointed at the tombstone
  token_transactions: Array<{ id: string; user_id: string; amount: number }>;
  purchase_transactions: Array<{ id: string; user_id: string }>;
  moderation_actions: Array<{ id: string; target_id: string }>;
}

class FakeAccountStore implements AccountStore {
  usernames = new Map<string, string>();
  deletions: DeletionRequestRow[] = [];
  exports: DataExportRow[] = [];
  policies: PolicyVersionRow[] = [];
  acceptances: TermsAcceptanceRow[] = [];
  consents: PrivacyConsentRow[] = [];
  sim: SimTables = {
    gameplay_sessions: [],
    player_progression: [],
    player_achievements: [],
    passkeys: [],
    token_transactions: [],
    purchase_transactions: [],
    moderation_actions: [],
  };

  async getProfileUsername(userId: string) {
    return this.usernames.get(userId) ?? null;
  }
  async getActiveDeletionRequest(userId: string) {
    return (
      this.deletions.find((d) => d.user_id === userId && (d.status === "grace_period" || d.status === "purging")) ??
      null
    );
  }
  async getLatestDeletionRequest(userId: string) {
    const mine = this.deletions.filter((d) => d.user_id === userId);
    return mine.length ? mine[mine.length - 1]! : null;
  }
  async insertDeletionRequest(userId: string, graceUntil: string, reason: string | null) {
    const row: DeletionRequestRow = {
      id: uuid(),
      user_id: userId,
      status: "grace_period",
      reason,
      requested_at: now(),
      grace_until: graceUntil,
      purged_at: null,
      cancelled_at: null,
    };
    this.deletions.push(row);
    return row;
  }
  async cancelDeletionRequest(userId: string) {
    const row = this.deletions.find((d) => d.user_id === userId && d.status === "grace_period");
    if (!row) return null;
    row.status = "cancelled";
    row.cancelled_at = now();
    return row;
  }
  /** Models the `purge_account` RPC retention contract (see file header). */
  async purgeAccount(userId: string) {
    const tombstone = `deleted_${userId.replace(/-/g, "").slice(0, 21)}`;
    // Anonymize identity in place (the row is NOT dropped — the ledger needs it).
    this.usernames.set(userId, tombstone);
    // Delete personal data.
    const gpBefore = this.sim.gameplay_sessions.length;
    this.sim.gameplay_sessions = this.sim.gameplay_sessions.filter((r) => r.user_id !== userId);
    this.sim.player_progression = this.sim.player_progression.filter((r) => r.user_id !== userId);
    this.sim.player_achievements = this.sim.player_achievements.filter((r) => r.user_id !== userId);
    this.sim.passkeys = this.sim.passkeys.filter((r) => r.user_id !== userId);
    this.consents = this.consents.filter((r) => r.user_id !== userId);
    this.exports = this.exports.filter((r) => r.user_id !== userId);
    // RETAIN token_transactions / purchase_transactions / moderation_actions.
    const req = this.deletions.find((d) => d.user_id === userId && d.status === "grace_period");
    if (req) {
      req.status = "purged";
      req.purged_at = now();
    }
    return {
      user_id: userId,
      anonymized: true,
      gameplay_sessions_deleted: gpBefore - this.sim.gameplay_sessions.length,
    };
  }

  async insertExportRequest(userId: string) {
    const row: DataExportRow = {
      id: uuid(),
      user_id: userId,
      status: "requested",
      requested_at: now(),
      ready_at: null,
      storage_key: null,
      expires_at: null,
    };
    this.exports.push(row);
    return row;
  }
  async listExportRequests(userId: string) {
    return this.exports.filter((e) => e.user_id === userId).reverse();
  }
  async finalizeExport(requestId: string, _userId: string) {
    const row = this.exports.find((e) => e.id === requestId)!;
    row.status = "ready";
    row.ready_at = now();
    row.storage_key = `exports/${row.user_id}/${row.id}.json`;
    row.expires_at = new Date(Date.now() + 3_600_000).toISOString();
    return row;
  }
  async signExportUrl(storageKey: string) {
    return `https://dev.invalid/signed/${encodeURIComponent(storageKey)}`;
  }

  async currentPolicyVersions() {
    const byKind = new Map<string, PolicyVersionRow>();
    for (const p of this.policies) if (!byKind.has(p.kind)) byKind.set(p.kind, p);
    return [...byKind.values()];
  }
  async getPolicyVersion(kind: "terms" | "privacy", version: string) {
    return this.policies.find((p) => p.kind === kind && p.version === version) ?? null;
  }
  async listAcceptances(userId: string) {
    return this.acceptances.filter((a) => a.user_id === userId).reverse();
  }
  async insertAcceptance(userId: string, kind: "terms" | "privacy", version: string) {
    const existing = this.acceptances.find(
      (a) => a.user_id === userId && a.policy_kind === kind && a.policy_version === version,
    );
    if (existing) return existing;
    const row: TermsAcceptanceRow = {
      id: uuid(),
      user_id: userId,
      policy_kind: kind,
      policy_version: version,
      accepted_at: now(),
    };
    this.acceptances.push(row);
    return row;
  }
  async listConsents(userId: string) {
    return this.consents.filter((c) => c.user_id === userId);
  }
  async upsertConsent(userId: string, kind: "analytics" | "marketing_email", granted: boolean) {
    let row = this.consents.find((c) => c.user_id === userId && c.consent_kind === kind);
    if (row) {
      row.granted = granted;
      row.updated_at = now();
      return row;
    }
    row = { id: uuid(), user_id: userId, consent_kind: kind, granted, updated_at: now() };
    this.consents.push(row);
    return row;
  }
}

function seedPolicies(store: FakeAccountStore) {
  store.policies.push(
    { kind: "terms", version: "2026-01-01", effective_at: now(), url: null, content_hash: null, summary: null },
    { kind: "privacy", version: "2026-01-01", effective_at: now(), url: null, content_hash: null, summary: null },
  );
}

async function expectError(fn: () => Promise<unknown>, code: string): Promise<void> {
  try {
    await fn();
    assert.fail(`expected AppError '${code}' but none thrown`);
  } catch (e) {
    assert.equal((e as AppError).code, code, `expected ${code}, got ${(e as AppError).code}`);
  }
}

beforeEach(() => {
  // Deterministic config (30-day grace, 24h export) independent of the env.
  setAccountConfig({ deletionGraceDays: 30, exportTtlHours: 24 });
});

// --- deletion ---------------------------------------------------------------

test("requestDeletion requires the exact username and opens a grace period", async () => {
  const store = new FakeAccountStore();
  const uid = uuid();
  store.usernames.set(uid, "RhythmFan");

  await expectError(() => svc.requestDeletion(store, uid, { confirm_username: "wrong" }), "bad_request");

  const res = await svc.requestDeletion(store, uid, { confirm_username: "rhythmfan" });
  assert.equal(res.status, "grace_period");
  assert.ok(Date.parse(res.grace_until) > Date.now(), "grace_until is in the future");
  // ~30 days out (within a minute of tolerance).
  const days = (Date.parse(res.grace_until) - Date.now()) / 86_400_000;
  assert.ok(days > 29.9 && days < 30.1, `grace ~30d, got ${days}`);
});

test("requestDeletion rejects a second active request (409)", async () => {
  const store = new FakeAccountStore();
  const uid = uuid();
  store.usernames.set(uid, "fan");
  await svc.requestDeletion(store, uid, { confirm_username: "fan" });
  await expectError(() => svc.requestDeletion(store, uid, { confirm_username: "fan" }), "conflict");
});

test("cancelDeletion reverts a grace-period request and then refuses", async () => {
  const store = new FakeAccountStore();
  const uid = uuid();
  store.usernames.set(uid, "fan");
  await svc.requestDeletion(store, uid, { confirm_username: "fan" });

  const cancelled = await svc.cancelDeletion(store, uid);
  assert.equal(cancelled.status, "cancelled");
  assert.ok(cancelled.cancelled_at);

  // No active request now -> cancel reports the terminal state.
  await expectError(() => svc.cancelDeletion(store, uid), "bad_request");
});

test("getDeletion 404s with no request, returns the latest otherwise", async () => {
  const store = new FakeAccountStore();
  const uid = uuid();
  store.usernames.set(uid, "fan");
  await expectError(() => svc.getDeletion(store, uid), "not_found");
  await svc.requestDeletion(store, uid, { confirm_username: "fan" });
  const got = await svc.getDeletion(store, uid);
  assert.equal(got.status, "grace_period");
});

// --- the retention proof ----------------------------------------------------

test("purge erases PII + personal data but RETAINS the ledger and moderation audit", async () => {
  const store = new FakeAccountStore();
  const uid = uuid();
  store.usernames.set(uid, "DeleteMe");
  // Personal data.
  store.sim.gameplay_sessions.push({ id: uuid(), user_id: uid }, { id: uuid(), user_id: uid });
  store.sim.player_progression.push({ user_id: uid });
  store.sim.player_achievements.push({ user_id: uid });
  store.sim.passkeys.push({ user_id: uid });
  await store.upsertConsent(uid, "analytics", true);
  // Retained records.
  store.sim.token_transactions.push({ id: uuid(), user_id: uid, amount: 500 });
  store.sim.purchase_transactions.push({ id: uuid(), user_id: uid });
  store.sim.moderation_actions.push({ id: uuid(), target_id: uid });
  // An accepted-terms record (consent proof) is also retained.
  await store.insertAcceptance(uid, "terms", "2026-01-01");

  await svc.requestDeletion(store, uid, { confirm_username: "DeleteMe" });
  const summary = (await store.purgeAccount(uid)) as { anonymized: boolean; gameplay_sessions_deleted: number };

  // PII anonymized (row survives — the ledger references it — but is a tombstone).
  assert.equal(summary.anonymized, true);
  assert.match((await store.getProfileUsername(uid))!, /^deleted_/, "username is a tombstone");
  // Personal data deleted.
  assert.equal(store.sim.gameplay_sessions.filter((r) => r.user_id === uid).length, 0);
  assert.equal(store.sim.player_progression.length, 0);
  assert.equal(store.sim.player_achievements.length, 0);
  assert.equal(store.sim.passkeys.length, 0);
  assert.equal((await store.listConsents(uid)).length, 0, "consents deleted");
  assert.equal(summary.gameplay_sessions_deleted, 2);
  // Legally-retained records survive, still pointing at the tombstone.
  assert.equal(store.sim.token_transactions.filter((r) => r.user_id === uid).length, 1, "ledger retained");
  assert.equal(store.sim.purchase_transactions.filter((r) => r.user_id === uid).length, 1, "purchases retained");
  assert.equal(store.sim.moderation_actions.filter((r) => r.target_id === uid).length, 1, "moderation retained");
  assert.equal((await store.listAcceptances(uid)).length, 1, "terms-acceptance proof retained");
  // The deletion request is terminal.
  assert.equal((await store.getLatestDeletionRequest(uid))!.status, "purged");
});

// --- data export ------------------------------------------------------------

test("requestExport produces a ready bundle with a signed download URL", async () => {
  const store = new FakeAccountStore();
  const uid = uuid();
  const res = await svc.requestExport(store, uid);
  assert.equal(res.status, "ready");
  assert.ok(res.download_url && res.download_url.startsWith("https://"), "has a signed URL");
  assert.ok(res.expires_at && Date.parse(res.expires_at) > Date.now());

  const { items } = await svc.listExports(store, uid);
  assert.equal(items.length, 1);
  assert.equal(items[0]!.status, "ready");
});

// --- terms / consent --------------------------------------------------------

test("terms status re-prompts until the current version is accepted", async () => {
  const store = new FakeAccountStore();
  seedPolicies(store);
  const uid = uuid();

  let status = await svc.getTermsStatus(store, uid);
  assert.equal(status.policies.length, 2);
  assert.ok(status.policies.every((p) => !p.accepted), "nothing accepted yet");
  assert.deepEqual((await svc.termsOutstanding(store, uid)).sort(), ["privacy", "terms"]);
  await expectError(() => svc.assertTermsAccepted(store, uid), "forbidden");

  await svc.acceptTerms(store, uid, {
    acceptances: [
      { kind: "terms", version: "2026-01-01" },
      { kind: "privacy", version: "2026-01-01" },
    ],
  });
  status = await svc.getTermsStatus(store, uid);
  assert.ok(status.policies.every((p) => p.accepted), "all accepted now");
  await svc.assertTermsAccepted(store, uid); // does not throw
});

test("accepting a stale version still re-prompts after a version bump", async () => {
  const store = new FakeAccountStore();
  seedPolicies(store);
  const uid = uuid();
  await svc.acceptTerms(store, uid, { acceptances: [{ kind: "terms", version: "2026-01-01" }] });

  // Operator bumps the Terms version.
  store.policies.unshift({
    kind: "terms",
    version: "2026-06-01",
    effective_at: now(),
    url: null,
    content_hash: null,
    summary: "Updated terms",
  });
  const status = await svc.getTermsStatus(store, uid);
  const terms = status.policies.find((p) => p.kind === "terms")!;
  assert.equal(terms.current_version, "2026-06-01");
  assert.equal(terms.accepted, false, "must re-accept the bumped version");
  assert.equal(terms.accepted_version, "2026-01-01", "shows the prior acceptance");
});

test("acceptCurrentPolicies records every current version (signup gate) and is idempotent", async () => {
  const store = new FakeAccountStore();
  seedPolicies(store);
  const uid = uuid();

  // Before: both current policies are outstanding.
  assert.deepEqual((await svc.termsOutstanding(store, uid)).sort(), ["privacy", "terms"]);

  const kinds = await svc.acceptCurrentPolicies(store, uid);
  assert.deepEqual(kinds.sort(), ["privacy", "terms"]);
  // After: nothing outstanding — the upload gate now passes.
  assert.deepEqual(await svc.termsOutstanding(store, uid), []);
  await svc.assertTermsAccepted(store, uid); // does not throw

  // Idempotent: a second call does not duplicate acceptances.
  await svc.acceptCurrentPolicies(store, uid);
  assert.equal((await store.listAcceptances(uid)).length, 2);
});

test("acceptTerms rejects an unknown policy version (400)", async () => {
  const store = new FakeAccountStore();
  seedPolicies(store);
  await expectError(
    () => svc.acceptTerms(store, uuid(), { acceptances: [{ kind: "terms", version: "9.9.9" }] }),
    "bad_request",
  );
});

test("consent toggles are idempotent upserts", async () => {
  const store = new FakeAccountStore();
  const uid = uuid();
  const on = await svc.setConsent(store, uid, { consent_kind: "analytics", granted: true });
  assert.equal(on.granted, true);
  const off = await svc.setConsent(store, uid, { consent_kind: "analytics", granted: false });
  assert.equal(off.granted, false);
  const { items } = await svc.listConsents(store, uid);
  assert.equal(items.length, 1, "one row per (user, kind)");
  assert.equal(items[0]!.granted, false);
});
