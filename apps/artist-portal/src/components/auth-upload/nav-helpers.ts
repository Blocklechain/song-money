/**
 * Small navigation helpers for the auth flow. Pure except for reading
 * `window.location`, so the redirect-sanitization rule is unit testable.
 */

/**
 * Sanitize a post-sign-in redirect target: only a same-origin absolute PATH is
 * allowed (must start with a single "/", never "//" or a scheme), defaulting to
 * the dashboard. Prevents an open-redirect via a crafted `?next=` param.
 */
export function sanitizeNext(raw: string | null | undefined): string {
  if (!raw) return "/";
  let value = raw;
  try {
    value = decodeURIComponent(raw);
  } catch {
    return "/";
  }
  if (!value.startsWith("/")) return "/";
  if (value.startsWith("//")) return "/";
  // Reject control chars / backslashes that some browsers treat as "/".
  if (/[\\\x00-\x1f]/.test(value)) return "/";
  return value;
}

/** Read and sanitize the `next` query param from the current URL. */
export function safeNextPath(): string {
  if (typeof window === "undefined") return "/";
  const params = new URLSearchParams(window.location.search);
  return sanitizeNext(params.get("next"));
}
