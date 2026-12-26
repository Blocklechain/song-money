/**
 * Phase-7 CONTRACT tests (SPEC §14, §15, §23). Locks the new account-lifecycle,
 * policy/consent, and moderation-extension zod shapes: valid payloads parse,
 * invalid ones are rejected, and the retention/confirmation invariants hold.
 */
import { describe, it, expect } from "vitest";
import {
  // moderation extensions
  ReportKind,
  ReportStatus,
  CreateReportInput,
  ReportDecision,
  TakedownAction,
  TakedownRequest,
  SuspensionAction,
  // account lifecycle
  DeletionStatus,
  AccountDeletionRequest,
  CreateAccountDeletionInput,
  DataExportStatus,
  DataExportRequest,
  CreateDataExportInput,
  // policy / consent
  PolicyKind,
  PolicyVersion,
  TermsAcceptance,
  AcceptTermsInput,
  PrivacyConsent,
  SetConsentInput,
  TermsStatusResponse,
} from "../src/index.js";

const UUID = "11111111-1111-4111-8111-111111111111";
const UUID2 = "22222222-2222-4222-8222-222222222222";
const TS = "2026-06-01T00:00:00.000Z";

describe("moderation extensions (Phase-7, SPEC §15)", () => {
  it("ReportKind adds `user` to the Phase-1 target kinds", () => {
    expect(ReportKind.options).toEqual(["song", "campaign", "artist", "user"]);
    expect(ReportKind.parse("user")).toBe("user");
  });

  it("ReportStatus mirrors the moderation lifecycle states", () => {
    expect(ReportStatus.parse("under_review")).toBe("under_review");
    expect(() => ReportStatus.parse("nonsense")).toThrow();
  });

  it("CreateReportInput accepts a user report and rejects a bad reason", () => {
    expect(
      CreateReportInput.parse({ kind: "user", target_id: UUID, reason: "impersonation" }),
    ).toMatchObject({ kind: "user", reason: "impersonation" });
    expect(() =>
      CreateReportInput.parse({ kind: "user", target_id: UUID, reason: "not_a_reason" }),
    ).toThrow();
    expect(() =>
      CreateReportInput.parse({ kind: "user", target_id: "not-a-uuid", reason: "spam" }),
    ).toThrow();
  });

  it("ReportDecision carries an optional enforcement action", () => {
    expect(ReportDecision.parse({ status: "dismissed" })).toMatchObject({ status: "dismissed" });
    expect(
      ReportDecision.parse({ status: "actioned", action: "remove_song", notes: "DMCA" }),
    ).toMatchObject({ action: "remove_song" });
  });

  it("TakedownAction + SuspensionAction enumerate the enforcement verbs", () => {
    expect(TakedownAction.options).toContain("unpublish_campaign");
    expect(TakedownAction.options).toContain("remove_song");
    expect(SuspensionAction.options).toEqual(["suspend", "reinstate"]);
  });

  it("TakedownRequest (alias) requires the sworn statement to be true", () => {
    const base = {
      song_id: UUID,
      claimant_name: "Jane Rights",
      claimant_email: "jane@example.com",
      complaint_details: "This song uses my master without a license.",
    };
    expect(TakedownRequest.parse({ ...base, sworn_statement: true })).toMatchObject({
      sworn_statement: true,
    });
    expect(() => TakedownRequest.parse({ ...base, sworn_statement: false })).toThrow();
  });
});

describe("account lifecycle (Phase-7, SPEC §14)", () => {
  it("DeletionStatus + DataExportStatus enumerate their lifecycles", () => {
    expect(DeletionStatus.options).toEqual(["grace_period", "purging", "purged", "cancelled"]);
    expect(DataExportStatus.options).toContain("ready");
  });

  it("CreateAccountDeletionInput requires a confirming username", () => {
    expect(CreateAccountDeletionInput.parse({ confirm_username: "artist_jane" })).toMatchObject({
      confirm_username: "artist_jane",
    });
    expect(() => CreateAccountDeletionInput.parse({})).toThrow();
    expect(() => CreateAccountDeletionInput.parse({ confirm_username: "no" })).toThrow();
  });

  it("AccountDeletionRequest round-trips with nullable terminal timestamps", () => {
    const row = {
      id: UUID,
      user_id: UUID2,
      status: "grace_period",
      reason: null,
      requested_at: TS,
      grace_until: TS,
      purged_at: null,
      cancelled_at: null,
    };
    expect(AccountDeletionRequest.parse(row)).toEqual(row);
  });

  it("CreateDataExportInput is strict (no unknown fields)", () => {
    expect(CreateDataExportInput.parse({})).toEqual({});
    expect(() => CreateDataExportInput.parse({ userId: UUID })).toThrow();
  });

  it("DataExportRequest requires a URL for download_url when present", () => {
    const row = {
      id: UUID,
      user_id: UUID2,
      status: "ready",
      requested_at: TS,
      ready_at: TS,
      download_url: "https://r2.example.com/export/abc?sig=xyz",
      expires_at: TS,
    };
    expect(DataExportRequest.parse(row)).toEqual(row);
    expect(() => DataExportRequest.parse({ ...row, download_url: "not a url" })).toThrow();
  });
});

describe("policy / consent (Phase-7, SPEC §14, §15)", () => {
  it("PolicyKind + PolicyVersion parse a published terms version", () => {
    expect(PolicyKind.options).toEqual(["terms", "privacy"]);
    expect(
      PolicyVersion.parse({
        kind: "terms",
        version: "2026-01-01",
        effective_at: TS,
        url: "https://song.money/legal/terms",
        content_hash: "a".repeat(64),
        summary: null,
      }),
    ).toMatchObject({ kind: "terms", version: "2026-01-01" });
  });

  it("AcceptTermsInput requires at least one acceptance", () => {
    expect(
      AcceptTermsInput.parse({ acceptances: [{ kind: "terms", version: "2026-01-01" }] }),
    ).toMatchObject({ acceptances: [{ kind: "terms" }] });
    expect(() => AcceptTermsInput.parse({ acceptances: [] })).toThrow();
  });

  it("TermsAcceptance + PrivacyConsent + SetConsentInput round-trip", () => {
    expect(
      TermsAcceptance.parse({
        id: UUID,
        user_id: UUID2,
        policy_kind: "privacy",
        policy_version: "1.0.0",
        accepted_at: TS,
      }),
    ).toMatchObject({ policy_kind: "privacy" });
    expect(
      PrivacyConsent.parse({
        id: UUID,
        user_id: UUID2,
        consent_kind: "analytics",
        granted: false,
        updated_at: TS,
      }),
    ).toMatchObject({ granted: false });
    expect(SetConsentInput.parse({ consent_kind: "marketing_email", granted: true })).toMatchObject({
      granted: true,
    });
  });

  it("TermsStatusResponse reflects per-policy acceptance posture", () => {
    const res = {
      policies: [
        { kind: "terms", current_version: "2026-01-01", accepted_version: "2026-01-01", accepted: true },
        { kind: "privacy", current_version: "2026-01-01", accepted_version: null, accepted: false },
      ],
    };
    expect(TermsStatusResponse.parse(res)).toEqual(res);
  });
});
