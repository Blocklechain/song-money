/**
 * Module-local DTOs for auth endpoints NOT covered by `@songmoney/contracts`
 * (password recovery, email-verification resend, account deletion, and the
 * WebAuthn/passkey ceremonies).
 *
 * The shapes that DO exist in contracts — `SignupRequest`, `SigninRequest`,
 * `AuthResponse`, `AuthUser`, `AuthSession`, `MeResponse`, `SignoutResponse` —
 * are imported and used verbatim; they are never redefined here.
 *
 * Passkey request/response objects are the standard WebAuthn JSON structures
 * produced and consumed by `@simplewebauthn/server`; the library performs the
 * authoritative structural + cryptographic validation during verification, so
 * these zod schemas guard only the envelope fields this API owns. (These SHOULD
 * ultimately live in `@songmoney/contracts`; see the module README / root needs.)
 */
import { z } from "zod";
import { Email } from "@songmoney/contracts";

/** POST /auth/recover — begin password recovery (email a reset link). */
export const PasswordRecoveryRequest = z.object({
  email: Email,
});
export type PasswordRecoveryRequest = z.infer<typeof PasswordRecoveryRequest>;

/** POST /auth/verify-email/resend — re-send the email-verification link. */
export const ResendVerificationRequest = z.object({
  email: Email,
});
export type ResendVerificationRequest = z.infer<typeof ResendVerificationRequest>;

/**
 * Generic acknowledgement for recovery / resend. Deliberately does NOT reveal
 * whether the email exists (avoids account enumeration). In the development
 * adapter a labeled `dev_action_link` is returned so local flows are testable
 * without SMTP; it is never present in production responses.
 */
export const AuthActionAck = z.object({
  ok: z.literal(true),
  /** DEV ONLY: the action link that production would email. Null otherwise. */
  dev_action_link: z.string().nullable().default(null),
});
export type AuthActionAck = z.infer<typeof AuthActionAck>;

/** DELETE /auth/me — permanently delete the authenticated account (SPEC §14). */
export const AccountDeletionRequest = z.object({
  /** Must echo the caller's exact username to confirm intent. */
  confirm_username: z.string().min(1).max(30),
});
export type AccountDeletionRequest = z.infer<typeof AccountDeletionRequest>;

export const AccountDeletionResponse = z.object({
  deleted: z.literal(true),
  user_id: z.string().uuid(),
});
export type AccountDeletionResponse = z.infer<typeof AccountDeletionResponse>;

// --- Passkey (WebAuthn) ceremonies (SPEC §14) --------------------------------

/**
 * The WebAuthn options JSON is produced by the server and passed opaquely to the
 * browser's `navigator.credentials.*`. We type it as a record; `@simplewebauthn`
 * owns the precise shape.
 */
export const WebAuthnOptionsResponse = z.object({
  /** Opaque ceremony id used to look up the stored challenge on verify. */
  ceremony_id: z.string().uuid(),
  options: z.record(z.unknown()),
});
export type WebAuthnOptionsResponse = z.infer<typeof WebAuthnOptionsResponse>;

/** A friendly label the user gives a newly registered passkey. */
const PasskeyLabel = z.string().min(1).max(60).optional();

/** POST /auth/passkeys/register/verify */
export const PasskeyRegistrationVerifyRequest = z.object({
  ceremony_id: z.string().uuid(),
  label: PasskeyLabel,
  /** Raw `RegistrationResponseJSON` from `startRegistration()`. */
  response: z.record(z.unknown()),
});
export type PasskeyRegistrationVerifyRequest = z.infer<typeof PasskeyRegistrationVerifyRequest>;

/** A stored passkey as exposed to the owner (never includes the public key). */
export const PasskeySummary = z.object({
  credential_id: z.string(),
  label: z.string().nullable(),
  device_type: z.string(),
  backed_up: z.boolean(),
  created_at: z.string(),
  last_used_at: z.string().nullable(),
});
export type PasskeySummary = z.infer<typeof PasskeySummary>;

export const PasskeyRegistrationVerifyResponse = z.object({
  verified: z.literal(true),
  passkey: PasskeySummary,
});
export type PasskeyRegistrationVerifyResponse = z.infer<typeof PasskeyRegistrationVerifyResponse>;

/**
 * POST /auth/passkeys/authenticate/options — begin passkey sign-in.
 * `identifier` is optional: when omitted the ceremony is discoverable
 * (resident-key / usernameless) login.
 */
export const PasskeyAuthenticationOptionsRequest = z.object({
  identifier: z.string().min(1).max(254).optional(),
});
export type PasskeyAuthenticationOptionsRequest = z.infer<typeof PasskeyAuthenticationOptionsRequest>;

/** POST /auth/passkeys/authenticate/verify */
export const PasskeyAuthenticationVerifyRequest = z.object({
  ceremony_id: z.string().uuid(),
  /** Raw `AuthenticationResponseJSON` from `startAuthentication()`. */
  response: z.record(z.unknown()),
});
export type PasskeyAuthenticationVerifyRequest = z.infer<typeof PasskeyAuthenticationVerifyRequest>;

export const PasskeyListResponse = z.object({
  passkeys: z.array(PasskeySummary),
});
export type PasskeyListResponse = z.infer<typeof PasskeyListResponse>;
