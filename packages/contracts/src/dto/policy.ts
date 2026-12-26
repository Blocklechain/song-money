/**
 * Policy / consent DTOs (Phase-7, SPEC §14, §15 App Store privacy + terms).
 *
 * Two things the store review and the law both require: an auditable record
 * that a user ACCEPTED the current Terms / Privacy Policy (gating signup and
 * upload), and a record of granular PRIVACY CONSENT toggles (e.g. analytics)
 * the user can change. The SERVER is the sole authority over which policy
 * version is current and what each user has accepted/consented to (§27).
 */
import { z } from "zod";
import { Uuid, IsoTimestamp, ContentHash } from "../common.js";

/** Which policy document. */
export const PolicyKind = z.enum(["terms", "privacy"]);
export type PolicyKind = z.infer<typeof PolicyKind>;

/** A policy version string, e.g. "2026-01-01" or "1.3.0". */
export const PolicyVersionId = z.string().min(1).max(40);
export type PolicyVersionId = z.infer<typeof PolicyVersionId>;

/**
 * A published policy version (`public.policy_versions`). Public-read: clients
 * fetch the current version to show + require acceptance of.
 */
export const PolicyVersion = z.object({
  kind: PolicyKind,
  version: PolicyVersionId,
  /** When this version takes effect. */
  effective_at: IsoTimestamp,
  /** Canonical URL of the rendered document (optional). */
  url: z.string().url().max(2048).nullable(),
  /** sha-256 of the exact document text accepted, for an audit trail (optional). */
  content_hash: ContentHash.nullable(),
  /** One-line human summary of what changed (optional). */
  summary: z.string().max(500).nullable(),
});
export type PolicyVersion = z.infer<typeof PolicyVersion>;

/** A recorded acceptance (`public.terms_acceptances`). */
export const TermsAcceptance = z.object({
  id: Uuid,
  user_id: Uuid,
  policy_kind: PolicyKind,
  policy_version: PolicyVersionId,
  accepted_at: IsoTimestamp,
});
export type TermsAcceptance = z.infer<typeof TermsAcceptance>;

/**
 * POST /account/terms — accept one or more current policy versions. The client
 * echoes the exact (kind, version) pair it was shown; the server validates it
 * against the current `policy_versions` row before recording.
 */
export const AcceptTermsInput = z.object({
  acceptances: z
    .array(z.object({ kind: PolicyKind, version: PolicyVersionId }))
    .min(1)
    .max(8),
});
export type AcceptTermsInput = z.infer<typeof AcceptTermsInput>;

/** Granular consent categories a user can toggle. */
export const ConsentKind = z.enum(["analytics", "marketing_email"]);
export type ConsentKind = z.infer<typeof ConsentKind>;

/** A consent toggle state (`public.privacy_consents`). */
export const PrivacyConsent = z.object({
  id: Uuid,
  user_id: Uuid,
  consent_kind: ConsentKind,
  granted: z.boolean(),
  updated_at: IsoTimestamp,
});
export type PrivacyConsent = z.infer<typeof PrivacyConsent>;

/** PUT /account/consent — set a single consent toggle. */
export const SetConsentInput = z.object({
  consent_kind: ConsentKind,
  granted: z.boolean(),
});
export type SetConsentInput = z.infer<typeof SetConsentInput>;

/**
 * GET /account/terms — the user's acceptance posture: the current policy
 * versions and whether the caller has accepted each (so the client knows
 * whether to re-prompt).
 */
export const TermsStatusResponse = z.object({
  policies: z.array(
    z.object({
      kind: PolicyKind,
      current_version: PolicyVersionId,
      accepted_version: PolicyVersionId.nullable(),
      accepted: z.boolean(),
    }),
  ),
});
export type TermsStatusResponse = z.infer<typeof TermsStatusResponse>;
