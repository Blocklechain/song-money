/**
 * External discovery links (SPEC §13) — STRICT API-FREE. Artists paste public
 * Spotify / SoundCloud links for Listen/Follow buttons and optional
 * unauthenticated oEmbed enrichment. NEVER OAuth, API keys, or audio import.
 * Treat all third-party metadata/embeds as untrusted (allowlisted providers).
 */
import { z } from "zod";

/** Allowlisted providers (SPEC §13). No others are accepted. */
export const ExternalLinkProvider = z.enum(["spotify", "soundcloud"]);
export type ExternalLinkProvider = z.infer<typeof ExternalLinkProvider>;

/** What a public link points at. */
export const ExternalLinkKind = z.enum(["artist", "track", "album"]);
export type ExternalLinkKind = z.infer<typeof ExternalLinkKind>;

/** Allowlisted public hostnames per provider (used by the validator). */
export const PROVIDER_HOSTS: Record<ExternalLinkProvider, readonly string[]> = {
  spotify: ["open.spotify.com"],
  soundcloud: ["soundcloud.com", "on.soundcloud.com", "m.soundcloud.com"],
};

/** A validated external link as stored and returned. */
export const ExternalLink = z.object({
  provider: ExternalLinkProvider,
  kind: ExternalLinkKind,
  /** Normalized canonical public URL (https, allowlisted host). */
  url: z.string().url().max(2048),
  /** Provider-local resource id parsed from the URL when recognizable. */
  resource_id: z.string().max(256).nullable().default(null),
  /** Whether optional oEmbed enrichment succeeded (never required — SPEC §13). */
  enriched: z.boolean().default(false),
});
export type ExternalLink = z.infer<typeof ExternalLink>;

/** Raw link input before validation/normalization. */
export const ExternalLinkInput = z.object({
  provider: ExternalLinkProvider,
  url: z.string().url().max(2048),
});
export type ExternalLinkInput = z.infer<typeof ExternalLinkInput>;

/** Result of validating a single public link. */
export const ExternalLinkValidation = z.object({
  valid: z.boolean(),
  provider: ExternalLinkProvider,
  kind: ExternalLinkKind.nullable().default(null),
  normalized_url: z.string().url().nullable().default(null),
  resource_id: z.string().max(256).nullable().default(null),
  /** Reason when `valid` is false (e.g. "host_not_allowlisted"). */
  reason: z.string().max(200).nullable().default(null),
});
export type ExternalLinkValidation = z.infer<typeof ExternalLinkValidation>;
