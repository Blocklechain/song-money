/**
 * External discovery-link validation (SPEC §13) — STRICT API-FREE. Pure
 * URL/allowlist parsing: no network, no credentials, no OAuth. Rejects anything
 * that is not an https URL on an allowlisted provider host. Parses the link
 * `kind` (artist/track/album) and provider-local `resource_id` best-effort.
 *
 * The provider host allowlist is the single source of truth in
 * `@songmoney/contracts` (PROVIDER_HOSTS); this module never widens it.
 */
import {
  PROVIDER_HOSTS,
  type ExternalLinkKind,
  type ExternalLinkProvider,
  type ExternalLinkValidation,
} from "@songmoney/contracts";

/** All allowlisted hosts → provider, for host-first detection. */
const HOST_TO_PROVIDER: ReadonlyMap<string, ExternalLinkProvider> = new Map(
  (Object.entries(PROVIDER_HOSTS) as [ExternalLinkProvider, readonly string[]][]).flatMap(([provider, hosts]) =>
    hosts.map((h) => [h, provider] as const),
  ),
);

function fail(provider: ExternalLinkProvider, reason: string): ExternalLinkValidation {
  return { valid: false, provider, kind: null, normalized_url: null, resource_id: null, reason };
}

/** Spotify resource ids are 22 base62 chars. */
const SPOTIFY_ID = /^[A-Za-z0-9]{22}$/;

function parseSpotify(u: URL): { kind: ExternalLinkKind; resourceId: string | null; normalized: string } | null {
  // Strip an optional locale segment: /intl-de/track/ID
  const segments = u.pathname.split("/").filter(Boolean);
  const parts = segments[0]?.startsWith("intl-") ? segments.slice(1) : segments;
  const type = parts[0];
  const id = parts[1];
  let kind: ExternalLinkKind;
  if (type === "track") kind = "track";
  else if (type === "album") kind = "album";
  else if (type === "artist") kind = "artist";
  else return null;
  if (!id || !SPOTIFY_ID.test(id)) return null;
  // Canonical form drops query/fragment and locale.
  const normalized = `https://open.spotify.com/${kind}/${id}`;
  return { kind, resourceId: id, normalized };
}

function parseSoundcloud(u: URL): { kind: ExternalLinkKind; resourceId: string | null; normalized: string } | null {
  const host = u.hostname.toLowerCase();
  // Short links (on.soundcloud.com/xxxx) can't be resolved API-free → treat as
  // a track link, resource_id unknown.
  if (host === "on.soundcloud.com") {
    const slug = u.pathname.split("/").filter(Boolean)[0];
    if (!slug) return null;
    return { kind: "track", resourceId: null, normalized: `https://on.soundcloud.com/${slug}` };
  }
  const parts = u.pathname.split("/").filter(Boolean);
  if (parts.length === 0) return null;
  const artist = parts[0]!;
  const reserved = new Set(["you", "discover", "stream", "search", "upload", "settings", "pages", "tags"]);
  if (reserved.has(artist.toLowerCase())) return null;

  if (parts.length === 1) {
    return { kind: "artist", resourceId: artist, normalized: `https://soundcloud.com/${artist}` };
  }
  if (parts.length >= 3 && parts[1] === "sets") {
    const set = parts[2]!;
    return { kind: "album", resourceId: `${artist}/sets/${set}`, normalized: `https://soundcloud.com/${artist}/sets/${set}` };
  }
  // artist/track
  const track = parts[1]!;
  // Skip SoundCloud sub-pages that aren't tracks.
  if (["sets", "reposts", "tracks", "albums", "likes", "followers", "following"].includes(track.toLowerCase())) {
    return { kind: "artist", resourceId: artist, normalized: `https://soundcloud.com/${artist}` };
  }
  return { kind: "track", resourceId: `${artist}/${track}`, normalized: `https://soundcloud.com/${artist}/${track}` };
}

/**
 * Validate and normalize a single pasted public link. `providerHint` (when the
 * caller already declared a provider) must agree with the detected host.
 */
export function validateExternalLink(rawUrl: string, providerHint?: ExternalLinkProvider): ExternalLinkValidation {
  let u: URL;
  try {
    u = new URL(rawUrl.trim());
  } catch {
    return fail(providerHint ?? "spotify", "invalid_url");
  }

  if (u.protocol !== "https:") {
    return fail(providerHint ?? "spotify", "insecure_scheme");
  }

  const host = u.hostname.toLowerCase();
  const provider = HOST_TO_PROVIDER.get(host);
  if (!provider) {
    return fail(providerHint ?? "spotify", "host_not_allowlisted");
  }
  if (providerHint && providerHint !== provider) {
    return fail(providerHint, "provider_host_mismatch");
  }

  const parsed = provider === "spotify" ? parseSpotify(u) : parseSoundcloud(u);
  if (!parsed) {
    return fail(provider, "unrecognized_resource");
  }

  return {
    valid: true,
    provider,
    kind: parsed.kind,
    normalized_url: parsed.normalized,
    resource_id: parsed.resourceId,
    reason: null,
  };
}
