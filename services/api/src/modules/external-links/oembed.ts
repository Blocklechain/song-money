/**
 * OPTIONAL keyless oEmbed enrichment (SPEC §13). Public, unauthenticated oEmbed
 * endpoints only — NEVER OAuth, API keys, or audio import. Enrichment is never
 * required: on any failure (non-allowlisted provider, network error, timeout,
 * malformed body) the caller falls back to manual metadata entry.
 *
 * Third-party responses are treated as UNTRUSTED: only known scalar fields are
 * read, coerced to strings, length-capped, and stripped of HTML/control
 * characters. The embed `html` field is deliberately NOT returned (it is never
 * rendered by this service).
 */
import type { ExternalLinkProvider } from "@songmoney/contracts";

/** Allowlisted, keyless oEmbed endpoints (provider → endpoint builder). */
const OEMBED_ENDPOINTS: Record<ExternalLinkProvider, (url: string) => string> = {
  spotify: (url) => `https://open.spotify.com/oembed?url=${encodeURIComponent(url)}`,
  soundcloud: (url) => `https://soundcloud.com/oembed?format=json&url=${encodeURIComponent(url)}`,
};

/** Sanitized, trusted-shape subset of an oEmbed response. */
export interface OEmbedMetadata {
  title: string | null;
  author: string | null;
  thumbnailUrl: string | null;
  provider: ExternalLinkProvider;
}

export interface OEmbedOptions {
  /** Injectable fetch for tests; defaults to global fetch. */
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
}

/** Remove tags + control chars and cap length — never trust remote strings. */
function sanitizeText(value: unknown, maxLen: number): string | null {
  if (typeof value !== "string") return null;
  const cleaned = value
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u001f\u007f]/g, " ")
    .replace(/<[^>]*>/g, "")
    .trim();
  if (cleaned.length === 0) return null;
  return cleaned.slice(0, maxLen);
}

/** Only accept an https URL for the thumbnail; otherwise drop it. */
function sanitizeHttpsUrl(value: unknown): string | null {
  if (typeof value !== "string") return null;
  try {
    const u = new URL(value.trim());
    return u.protocol === "https:" ? u.toString().slice(0, 2048) : null;
  } catch {
    return null;
  }
}

/**
 * Fetch optional oEmbed metadata for an already-validated, normalized provider
 * URL. Returns null on any problem (never throws) so publishing is never
 * blocked by enrichment.
 */
export async function enrichViaOEmbed(
  provider: ExternalLinkProvider,
  normalizedUrl: string,
  opts: OEmbedOptions = {},
): Promise<OEmbedMetadata | null> {
  const build = OEMBED_ENDPOINTS[provider];
  if (!build) return null; // provider not allowlisted for enrichment

  const doFetch = opts.fetchImpl ?? globalThis.fetch;
  const timeoutMs = opts.timeoutMs ?? 2500;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);

  try {
    const res = await doFetch(build(normalizedUrl), {
      method: "GET",
      signal: controller.signal,
      headers: { Accept: "application/json" },
    });
    if (!res.ok) return null;

    const ct = res.headers.get("content-type") ?? "";
    if (!ct.toLowerCase().includes("json")) return null;

    const body: unknown = await res.json();
    if (typeof body !== "object" || body === null) return null;
    const rec = body as Record<string, unknown>;

    const meta: OEmbedMetadata = {
      title: sanitizeText(rec.title, 300),
      author: sanitizeText(rec.author_name, 200),
      thumbnailUrl: sanitizeHttpsUrl(rec.thumbnail_url),
      provider,
    };
    // Require at least one useful field, else treat as a miss.
    if (!meta.title && !meta.author && !meta.thumbnailUrl) return null;
    return meta;
  } catch {
    return null; // network error / timeout / malformed JSON → manual fallback
  } finally {
    clearTimeout(timer);
  }
}
