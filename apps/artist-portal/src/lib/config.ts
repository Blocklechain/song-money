/**
 * Runtime configuration for the Artist Portal (SPEC §2B).
 *
 * The portal is a client-driven console: it calls `services/api` from the
 * browser with the signed-in artist's bearer token. Config is therefore read
 * from `NEXT_PUBLIC_*` env vars (inlined at build time by Next). There are no
 * secrets here — the API enforces all authorization server-side (SPEC §16).
 */

function stripTrailingSlash(url: string): string {
  return url.replace(/\/+$/, "");
}

export const config = {
  /** Base URL of the services/api endpoints the portal calls. */
  apiBaseUrl: stripTrailingSlash(
    process.env.NEXT_PUBLIC_API_BASE_URL ?? "http://localhost:8787",
  ),

  /** Public canonical origin of this portal. */
  portalUrl: stripTrailingSlash(process.env.NEXT_PUBLIC_PORTAL_URL ?? "http://localhost:3001"),

  /** Brand name shown in the nav / titles. */
  siteName: process.env.NEXT_PUBLIC_SITE_NAME ?? "song.money Rhythm",

  /**
   * WebAuthn relying-party id for passkeys (SPEC §14). `undefined` lets the
   * browser infer the effective domain (correct for localhost dev).
   */
  webauthnRpId: process.env.NEXT_PUBLIC_WEBAUTHN_RP_ID || undefined,
} as const;
