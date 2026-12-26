/**
 * Token economy contracts (SPEC §10). Two token kinds, server-authoritative
 * balances, and an immutable, idempotent transaction ledger. Free promotional
 * grants are tracked separately from purchased credits (SPEC §10).
 */
import { z } from "zod";
import { Uuid, IsoTimestamp } from "./common.js";

/**
 * Token kinds:
 *  - `upload` — artists; consumed when a song reaches `published` (SPEC §10).
 *  - `unlock` — players; consumed to permanently unlock a song (SPEC §10).
 */
export const TokenKind = z.enum(["upload", "unlock"]);
export type TokenKind = z.infer<typeof TokenKind>;

/** Whether a balance bucket is a free grant or purchased (kept separate). */
export const TokenSource = z.enum(["free", "purchased"]);
export type TokenSource = z.infer<typeof TokenSource>;

/**
 * Ledger reasons — why a token balance changed. Positive-delta reasons grant;
 * negative-delta reasons consume; refund/revocation reverse.
 */
export const TokenReason = z.enum([
  "signup_grant", // +10 upload / +100 unlock on account creation
  "purchase", // +N from a verified Apple IAP
  "super_upload_grant", // bulk-publish entitlement side effects
  "publish_consume", // -1 upload token when a song is published
  "unlock_consume", // -1 unlock token when a player unlocks a song
  "refund", // reverse a purchase (Apple refund/revocation)
  "revocation", // admin/entitlement revocation
  "adjustment", // manual correction (audited)
]);
export type TokenReason = z.infer<typeof TokenReason>;

/** Per-user, per-kind balance (server-authoritative). */
export const TokenAccount = z.object({
  account_id: Uuid,
  user_id: Uuid,
  kind: TokenKind,
  /** Free promotional balance (never refundable). */
  free_balance: z.number().int().min(0),
  /** Purchased balance (refundable/revocable). */
  purchased_balance: z.number().int().min(0),
  updated_at: IsoTimestamp,
});
export type TokenAccount = z.infer<typeof TokenAccount>;

/** One immutable ledger row. `delta` is signed; `idempotency_key` dedupes. */
export const TokenTransaction = z.object({
  transaction_id: Uuid,
  user_id: Uuid,
  kind: TokenKind,
  source: TokenSource,
  reason: TokenReason,
  delta: z.number().int(),
  /** Balance (of the affected source bucket) after applying delta. */
  balance_after: z.number().int().min(0),
  /** Dedupe key for exactly-once application (SPEC §10). */
  idempotency_key: z.string().min(1).max(128),
  /** Optional linkage, e.g. song_id for publish, purchase_id for IAP. */
  reference_id: Uuid.nullable().default(null),
  created_at: IsoTimestamp,
});
export type TokenTransaction = z.infer<typeof TokenTransaction>;
