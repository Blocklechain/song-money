/**
 * Passkey (WebAuthn) ceremony orchestration for the portal (SPEC §14). Wraps
 * the two-step options→verify exchange with the auth API around the native
 * browser ceremony in {@link ./webauthn}. The server (`@simplewebauthn/server`)
 * performs the authoritative cryptographic verification; this only shuttles the
 * standard JSON payloads.
 */
import { AuthResponse } from "@songmoney/contracts";
import type { ApiClient } from "@/lib/api";
import {
  PasskeyListResponse,
  PasskeyRegistrationVerifyResponse,
  WebAuthnOptionsResponse,
  type PasskeySummary,
} from "./contracts";
import {
  isPasskeySupported,
  runAuthentication,
  runRegistration,
  type CreationOptionsJSON,
  type RequestOptionsJSON,
} from "./webauthn";

export { isPasskeySupported };

/** List the signed-in account's registered passkeys. */
export async function listPasskeys(api: ApiClient): Promise<PasskeySummary[]> {
  const res = await api.request("/auth/passkeys", { method: "GET", schema: PasskeyListResponse });
  return res.passkeys;
}

/** Register a new passkey for the signed-in account; returns the stored summary. */
export async function registerPasskey(api: ApiClient, label?: string): Promise<PasskeySummary> {
  if (!isPasskeySupported()) throw new Error("Passkeys are not supported on this device.");
  const options = await api.request("/auth/passkeys/register/options", {
    method: "POST",
    body: {},
    schema: WebAuthnOptionsResponse,
  });
  const response = await runRegistration(options.options as unknown as CreationOptionsJSON);
  const verified = await api.request("/auth/passkeys/register/verify", {
    method: "POST",
    body: { ceremony_id: options.ceremony_id, label, response },
    schema: PasskeyRegistrationVerifyResponse,
  });
  return verified.passkey;
}

/** Remove a registered passkey by its credential id. */
export async function removePasskey(api: ApiClient, credentialId: string): Promise<void> {
  await api.request(`/auth/passkeys/${encodeURIComponent(credentialId)}`, { method: "DELETE" });
}

/**
 * Passkey sign-in. `identifier` (username/email) is optional — omit it for a
 * discoverable (usernameless) login. Returns the issued session for the session
 * layer's `establish()`.
 */
export async function authenticateWithPasskey(
  api: ApiClient,
  identifier?: string,
): Promise<AuthResponse> {
  if (!isPasskeySupported()) throw new Error("Passkeys are not supported on this device.");
  const options = await api.request("/auth/passkeys/authenticate/options", {
    method: "POST",
    body: identifier ? { identifier } : {},
    schema: WebAuthnOptionsResponse,
  });
  const response = await runAuthentication(options.options as unknown as RequestOptionsJSON);
  return api.request("/auth/passkeys/authenticate/verify", {
    method: "POST",
    body: { ceremony_id: options.ceremony_id, response },
    schema: AuthResponse,
  });
}
