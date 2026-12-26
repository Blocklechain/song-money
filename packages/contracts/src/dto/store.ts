/**
 * IAP store + StoreKit verification contracts (SPEC §10). All digital purchases
 * are Apple IAP ONLY — no crypto, no external payment path. Receipts are
 * verified SERVER-SIDE; a client "purchase succeeded" flag is never trusted.
 * Grants are deduped by Apple transaction id (UNIQUE in the schema) and applied
 * idempotently.
 *
 * Product pricing (SPEC §10 / 0003_seed.sql):
 *   upload_token_1   $1.00  → +1 upload token
 *   unlock_token_10  $1.00  → +10 unlock tokens
 *   super_upload     $19.99 → super-upload entitlement (one-time, non-consumable)
 */
import { z } from "zod";
import { Uuid } from "../common.js";
import { TokenKind } from "../tokens.js";
import { EntitlementKind, IapEnvironment, IapPlatform } from "../entitlements.js";
import { WalletResponse } from "./wallet.js";

/**
 * A purchasable product (GET /iap/products). Mirrors `token_products`: a product
 * either grants tokens of a `kind` (with `token_amount`) OR a durable
 * `entitlement` — never both. `price_display` is a presentational USD string
 * ("$1.00"); StoreKit remains the source of truth for the price actually shown.
 */
export const StoreProduct = z.object({
  sku: z.string(),
  apple_product_id: z.string(),
  kind: TokenKind.nullable().default(null),
  entitlement: EntitlementKind.nullable().default(null),
  token_amount: z.number().int().min(0).nullable().default(null),
  price_usd_cents: z.number().int().min(0),
  price_display: z.string(),
  title: z.string(),
  description: z.string(),
  active: z.boolean(),
});
export type StoreProduct = z.infer<typeof StoreProduct>;

/** GET /iap/products — the active product catalog. */
export const StoreCatalogResponse = z.object({
  products: z.array(StoreProduct),
});
export type StoreCatalogResponse = z.infer<typeof StoreCatalogResponse>;

/** What a verified purchase credited (null fields = not that kind of grant). */
export const IapGrant = z.object({
  kind: TokenKind.nullable().default(null),
  token_amount: z.number().int().min(0).nullable().default(null),
  entitlement: EntitlementKind.nullable().default(null),
});
export type IapGrant = z.infer<typeof IapGrant>;

/**
 * Outcome of verifying + applying a purchase.
 *  - `granted`   — verified and applied (first time); `granted` is populated.
 *  - `duplicate` — transaction already applied; idempotent no-op (valid=true).
 *  - `invalid`   — receipt failed server-side verification (valid=false).
 *  - `refunded`  — Apple reports this transaction refunded; grant reversed.
 *  - `revoked`   — entitlement revoked; access removed.
 */
export const IapResult = z.enum(["granted", "duplicate", "invalid", "refunded", "revoked"]);
export type IapResult = z.infer<typeof IapResult>;

/**
 * POST /iap/validate request. Carries the StoreKit identifiers plus the signed
 * payload the server verifies. StoreKit 2 `signed_transaction` (JWS) is
 * preferred; the legacy base64 `receipt_data` is the fallback. At least one
 * MUST be present.
 */
export const IapValidateRequest = z
  .object({
    platform: IapPlatform.default("apple"),
    product_id: z.string().min(1).max(200),
    transaction_id: z.string().min(1).max(200),
    original_transaction_id: z.string().min(1).max(200).optional(),
    signed_transaction: z.string().min(1).optional(),
    receipt_data: z.string().min(1).optional(),
    environment: IapEnvironment.optional(),
  })
  .refine((v) => Boolean(v.signed_transaction) || Boolean(v.receipt_data), {
    message: "signed_transaction or receipt_data is required",
    path: ["signed_transaction"],
  });
export type IapValidateRequest = z.infer<typeof IapValidateRequest>;

/**
 * POST /iap/validate response. `wallet` reflects the balances AFTER a grant and
 * is null when nothing changed (duplicate / invalid / reversal).
 */
export const IapValidateResponse = z.object({
  valid: z.boolean(),
  result: IapResult,
  product_id: z.string(),
  transaction_id: z.string(),
  purchase_id: Uuid.nullable().default(null),
  granted: IapGrant.nullable().default(null),
  wallet: WalletResponse.nullable().default(null),
});
export type IapValidateResponse = z.infer<typeof IapValidateResponse>;
