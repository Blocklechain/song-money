/**
 * PURE grant-decision logic for Apple IAP (SPEC §10). No DB, no network — all of
 * these are deterministic functions so the economically-critical rules (what a
 * product grants, when a purchase is applied vs. deduped vs. reversed) are unit
 * testable without Postgres. The DB wiring lives in `service.ts` / `store.ts`.
 */
import type { IapGrant, IapResult, StoreProduct } from "@songmoney/contracts";
import type { VerifiedTransaction } from "./verifier.js";

/** A `token_products` row as stored in Postgres. */
export interface TokenProductRow {
  sku: string;
  apple_product_id: string | null;
  kind: "upload" | "unlock" | null;
  entitlement: "super_upload" | null;
  token_amount: number | null;
  price_usd_cents: number;
  active: boolean;
}

/** Render USD cents as a presentational price string ("$1.00", "$19.99"). */
export function priceDisplay(cents: number): string {
  return `$${(cents / 100).toFixed(2)}`;
}

const TITLES: Record<string, { title: string; description: string }> = {
  super_upload: {
    title: "Super Upload",
    description: "One-time entitlement to bulk-upload and publish your whole catalog.",
  },
};

/** Human title/description for a product (no columns exist for these in the DB). */
function labelFor(row: TokenProductRow): { title: string; description: string } {
  if (row.entitlement && TITLES[row.entitlement]) return TITLES[row.entitlement]!;
  const amount = row.token_amount ?? 0;
  const kind = row.kind ?? "token";
  const noun = amount === 1 ? `${kind} token` : `${kind} tokens`;
  return {
    title: `${amount} ${noun}`,
    description:
      kind === "upload"
        ? `Publish ${amount} more ${amount === 1 ? "song" : "songs"}.`
        : `Unlock ${amount} ${amount === 1 ? "song" : "songs"}.`,
  };
}

/** Map a product row to the public `StoreProduct` contract (GET /iap/products). */
export function toStoreProduct(row: TokenProductRow): StoreProduct {
  const { title, description } = labelFor(row);
  return {
    sku: row.sku,
    apple_product_id: row.apple_product_id ?? "",
    kind: row.kind,
    entitlement: row.entitlement,
    token_amount: row.token_amount,
    price_usd_cents: row.price_usd_cents,
    price_display: priceDisplay(row.price_usd_cents),
    title,
    description,
    active: row.active,
  };
}

/** What a product credits on a verified purchase. */
export function grantForProduct(row: TokenProductRow): IapGrant {
  return {
    kind: row.kind,
    token_amount: row.token_amount,
    entitlement: row.entitlement,
  };
}

/** Prior record of this Apple transaction, if any (dedupe input). */
export interface ExistingPurchase {
  status: "pending" | "verified" | "refunded" | "revoked";
}

/** The decision: what to report, and whether a fresh grant should be applied. */
export interface IapOutcome {
  result: IapResult;
  valid: boolean;
  /** True only when a NEW grant must be credited (first successful apply). */
  applyGrant: boolean;
}

/**
 * Decide the outcome of a validation call from the verification result and any
 * prior record of the same Apple transaction id. Idempotent: a transaction
 * already `verified` yields `duplicate` with no re-grant (SPEC §10 dedupe).
 */
export function decideIapOutcome(
  verified: VerifiedTransaction,
  existing: ExistingPurchase | null,
): IapOutcome {
  if (!verified.valid) {
    return { result: "invalid", valid: false, applyGrant: false };
  }
  if (verified.revocation === "refunded") {
    return { result: "refunded", valid: true, applyGrant: false };
  }
  if (verified.revocation === "revoked") {
    return { result: "revoked", valid: true, applyGrant: false };
  }
  if (existing && existing.status === "verified") {
    return { result: "duplicate", valid: true, applyGrant: false };
  }
  return { result: "granted", valid: true, applyGrant: true };
}

/** Deterministic idempotency key for the token-ledger row backing a purchase. */
export function purchaseIdempotencyKey(transactionId: string): string {
  return `purchase:${transactionId}`;
}
