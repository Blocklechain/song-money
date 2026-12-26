/**
 * Opaque offset cursor for campaign lists (SPEC §20 pagination). Mirrors the
 * catalog / leaderboards `o:<n>` base64url encoding exactly so the whole API
 * pages the same way. Pure — no IO, unit-testable headless.
 */
import { AppError } from "@songmoney/shared";

/** Encode a non-negative offset into an opaque cursor. */
export function encodeOffset(offset: number): string {
  return Buffer.from(`o:${offset}`, "utf8").toString("base64url");
}

/** Decode an opaque cursor back to its offset (0 when absent). Rejects garbage. */
export function decodeOffset(cursor: string | null | undefined): number {
  if (!cursor) return 0;
  let raw: string;
  try {
    raw = Buffer.from(cursor, "base64url").toString("utf8");
  } catch {
    throw AppError.badRequest("Invalid cursor");
  }
  const m = /^o:(\d+)$/.exec(raw);
  if (!m) throw AppError.badRequest("Invalid cursor");
  const n = Number.parseInt(m[1]!, 10);
  if (!Number.isSafeInteger(n) || n < 0) throw AppError.badRequest("Invalid cursor");
  return n;
}

/**
 * Given the offset a page started at, how many rows were requested (`limit`),
 * and whether the store found at least one MORE row beyond the page, compute the
 * next cursor (null at the end).
 */
export function nextOffsetCursor(offset: number, pageLen: number, hasMore: boolean): string | null {
  return hasMore ? encodeOffset(offset + pageLen) : null;
}
