/**
 * Upload terms-gate tests (SPEC §15). Proves the mandatory upload requirement is
 * enforced via the single server-owned acceptance record: an artist with an
 * outstanding current policy is blocked (403); once they have accepted every
 * current version the gate passes. Uses a minimal in-memory AccountStore so the
 * exact guard the create / bulk routes call is exercised headless (SPEC §23).
 */
import { describe, it, expect } from "vitest";
import { AppError } from "@songmoney/shared";
import type { PolicyKind } from "@songmoney/contracts";
import type { AccountStore, PolicyVersionRow, TermsAcceptanceRow } from "../account/store.js";
import { assertUploadTermsAccepted } from "./terms-gate.js";

/** Only the policy/terms reads the gate touches are implemented. */
function fakeStore(accepted: Array<{ kind: PolicyKind; version: string }>): AccountStore {
  const current: PolicyVersionRow[] = [
    { kind: "terms", version: "v1", effective_at: "2026-01-01T00:00:00Z", url: null, content_hash: null, summary: null },
    { kind: "privacy", version: "v1", effective_at: "2026-01-01T00:00:00Z", url: null, content_hash: null, summary: null },
  ];
  const acceptances: TermsAcceptanceRow[] = accepted.map((a, i) => ({
    id: `acc-${i}`,
    user_id: "u1",
    policy_kind: a.kind,
    policy_version: a.version,
    accepted_at: "2026-01-02T00:00:00Z",
  }));
  const notImpl = () => {
    throw new Error("not used by the upload gate");
  };
  return {
    currentPolicyVersions: async () => current,
    listAcceptances: async () => acceptances,
    getProfileUsername: notImpl,
    getActiveDeletionRequest: notImpl,
    getLatestDeletionRequest: notImpl,
    insertDeletionRequest: notImpl,
    cancelDeletionRequest: notImpl,
    purgeAccount: notImpl,
    insertExportRequest: notImpl,
    listExportRequests: notImpl,
    finalizeExport: notImpl,
    signExportUrl: notImpl,
    getPolicyVersion: notImpl,
    insertAcceptance: notImpl,
    listConsents: notImpl,
    upsertConsent: notImpl,
  } as unknown as AccountStore;
}

describe("assertUploadTermsAccepted (SPEC §15 upload gate)", () => {
  it("blocks when a current policy is outstanding", async () => {
    const store = fakeStore([{ kind: "terms", version: "v1" }]); // privacy missing
    await expect(assertUploadTermsAccepted("u1", store)).rejects.toMatchObject({
      code: "forbidden",
    });
  });

  it("blocks when nothing has been accepted", async () => {
    await expect(assertUploadTermsAccepted("u1", fakeStore([]))).rejects.toBeInstanceOf(AppError);
  });

  it("passes once every current version is accepted", async () => {
    const store = fakeStore([
      { kind: "terms", version: "v1" },
      { kind: "privacy", version: "v1" },
    ]);
    await expect(assertUploadTermsAccepted("u1", store)).resolves.toBeUndefined();
  });

  it("re-gates after a version bump (old acceptance no longer current)", async () => {
    const store = fakeStore([
      { kind: "terms", version: "v0" }, // stale
      { kind: "privacy", version: "v1" },
    ]);
    await expect(assertUploadTermsAccepted("u1", store)).rejects.toMatchObject({ code: "forbidden" });
  });
});
