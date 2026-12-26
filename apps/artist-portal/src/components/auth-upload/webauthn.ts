/**
 * Minimal, dependency-free WebAuthn (passkey) browser helpers (SPEC §14).
 *
 * The backend auth module drives passkeys with `@simplewebauthn/server`, whose
 * ceremony options are the standard base64url-encoded JSON and whose verify
 * endpoints accept the standard `RegistrationResponseJSON` /
 * `AuthenticationResponseJSON`. The portal scaffold intentionally ships NO
 * `@simplewebauthn/browser` dependency (its package.json is owned by the
 * foundation), so this module performs the same encode/decode transforms over
 * the native `navigator.credentials` API.
 *
 * Passkeys are offered only "where supported" (SPEC §14): callers must guard
 * with {@link isPasskeySupported} and fall back to password auth otherwise.
 *
 * Pure (the base64url + options/credential transforms) so they are unit
 * testable without a WebAuthn authenticator; {@link runRegistration} /
 * {@link runAuthentication} are the only functions that touch the browser API.
 */

/** base64url-encode an ArrayBuffer / typed-array view (no padding). */
export function bufferToBase64url(buffer: ArrayBuffer | Uint8Array): string {
  const bytes = buffer instanceof Uint8Array ? buffer : new Uint8Array(buffer);
  let binary = "";
  for (let i = 0; i < bytes.length; i += 1) binary += String.fromCharCode(bytes[i]!);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** Decode a base64url string into a fresh `Uint8Array`. */
export function base64urlToBytes(value: string): Uint8Array {
  const base64 = value.replace(/-/g, "+").replace(/_/g, "/");
  const padLen = base64.length % 4 === 0 ? 0 : 4 - (base64.length % 4);
  const padded = base64 + "=".repeat(padLen);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

/** True when this browser can create/use passkeys (SPEC §14 "where supported"). */
export function isPasskeySupported(): boolean {
  return (
    typeof window !== "undefined" &&
    typeof window.PublicKeyCredential !== "undefined" &&
    typeof navigator !== "undefined" &&
    !!navigator.credentials &&
    typeof navigator.credentials.create === "function" &&
    typeof navigator.credentials.get === "function"
  );
}

// ─── Options JSON → native options (decode base64url binary fields) ──────────

interface CredentialDescriptorJSON {
  id: string;
  type: string;
  transports?: string[];
}

/** The subset of `PublicKeyCredentialCreationOptionsJSON` we transform. */
export interface CreationOptionsJSON {
  challenge: string;
  user: { id: string; name: string; displayName: string };
  rp: unknown;
  pubKeyCredParams: unknown;
  excludeCredentials?: CredentialDescriptorJSON[];
  [k: string]: unknown;
}

/** The subset of `PublicKeyCredentialRequestOptionsJSON` we transform. */
export interface RequestOptionsJSON {
  challenge: string;
  allowCredentials?: CredentialDescriptorJSON[];
  [k: string]: unknown;
}

function toDescriptors(list: CredentialDescriptorJSON[] | undefined): PublicKeyCredentialDescriptor[] | undefined {
  if (!list) return undefined;
  return list.map((d) => ({
    id: base64urlToBytes(d.id),
    type: "public-key",
    transports: d.transports as AuthenticatorTransport[] | undefined,
  }));
}

export function toCreationOptions(json: CreationOptionsJSON): PublicKeyCredentialCreationOptions {
  return {
    ...(json as unknown as PublicKeyCredentialCreationOptions),
    challenge: base64urlToBytes(json.challenge),
    user: {
      ...(json.user as unknown as PublicKeyCredentialUserEntity),
      id: base64urlToBytes(json.user.id),
    },
    excludeCredentials: toDescriptors(json.excludeCredentials),
  };
}

export function toRequestOptions(json: RequestOptionsJSON): PublicKeyCredentialRequestOptions {
  return {
    ...(json as unknown as PublicKeyCredentialRequestOptions),
    challenge: base64urlToBytes(json.challenge),
    allowCredentials: toDescriptors(json.allowCredentials),
  };
}

// ─── Native credential → response JSON (the shape the server verifies) ───────

/** `RegistrationResponseJSON` (the `@simplewebauthn/server` input shape). */
export function registrationToJSON(credential: PublicKeyCredential): Record<string, unknown> {
  const response = credential.response as AuthenticatorAttestationResponse;
  const transports =
    typeof response.getTransports === "function" ? response.getTransports() : undefined;
  return {
    id: credential.id,
    rawId: bufferToBase64url(credential.rawId),
    type: credential.type,
    clientExtensionResults: credential.getClientExtensionResults(),
    authenticatorAttachment: credential.authenticatorAttachment ?? undefined,
    response: {
      clientDataJSON: bufferToBase64url(response.clientDataJSON),
      attestationObject: bufferToBase64url(response.attestationObject),
      transports,
    },
  };
}

/** `AuthenticationResponseJSON` (the `@simplewebauthn/server` input shape). */
export function authenticationToJSON(credential: PublicKeyCredential): Record<string, unknown> {
  const response = credential.response as AuthenticatorAssertionResponse;
  return {
    id: credential.id,
    rawId: bufferToBase64url(credential.rawId),
    type: credential.type,
    clientExtensionResults: credential.getClientExtensionResults(),
    authenticatorAttachment: credential.authenticatorAttachment ?? undefined,
    response: {
      clientDataJSON: bufferToBase64url(response.clientDataJSON),
      authenticatorData: bufferToBase64url(response.authenticatorData),
      signature: bufferToBase64url(response.signature),
      userHandle: response.userHandle ? bufferToBase64url(response.userHandle) : undefined,
    },
  };
}

/** Run the browser registration ceremony and return the server-ready JSON. */
export async function runRegistration(options: CreationOptionsJSON): Promise<Record<string, unknown>> {
  const credential = (await navigator.credentials.create({
    publicKey: toCreationOptions(options),
  })) as PublicKeyCredential | null;
  if (!credential) throw new Error("Passkey registration was cancelled.");
  return registrationToJSON(credential);
}

/** Run the browser authentication ceremony and return the server-ready JSON. */
export async function runAuthentication(options: RequestOptionsJSON): Promise<Record<string, unknown>> {
  const credential = (await navigator.credentials.get({
    publicKey: toRequestOptions(options),
  })) as PublicKeyCredential | null;
  if (!credential) throw new Error("Passkey sign-in was cancelled.");
  return authenticationToJSON(credential);
}
