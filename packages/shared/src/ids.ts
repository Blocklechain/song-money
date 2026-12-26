/**
 * Id helpers — UUIDv4 (DB primary keys) and short, URL-safe, prefixed ids for
 * human-facing handles (jobs, batches, sessions). No business logic.
 */

/** RFC-4122 v4 UUID using the platform Web Crypto (Node 20+, browsers). */
export function uuid(): string {
  return globalThis.crypto.randomUUID();
}

const ALPHABET = "0123456789abcdefghijklmnopqrstuvwxyz";

/** Crockford-ish lowercase base36 random token of `length` chars. */
export function shortId(length = 12): string {
  const bytes = new Uint8Array(length);
  globalThis.crypto.getRandomValues(bytes);
  let out = "";
  for (let i = 0; i < length; i++) {
    out += ALPHABET[bytes[i]! % ALPHABET.length];
  }
  return out;
}

/** Prefixed id, e.g. `prefixedId("job")` → "job_k3f9a1b2c7d8". */
export function prefixedId(prefix: string, length = 12): string {
  return `${prefix}_${shortId(length)}`;
}

/** Idempotency key: timestamp-seeded, collision-resistant for ledgers. */
export function idempotencyKey(): string {
  return `${Date.now().toString(36)}_${shortId(16)}`;
}
