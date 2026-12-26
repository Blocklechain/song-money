/**
 * IAP orchestration (SPEC §10): verify a StoreKit receipt server-side, then
 * grant the right bucket IDEMPOTENTLY. Client "purchase succeeded" flags are
 * never trusted — only a verifier result drives a grant, and dedupe is keyed on
 * the Apple transaction id (`purchase_transactions.transaction_id` UNIQUE +
 * the token-ledger idempotency key).
 *
 * The verification SEAM (dev vs. Apple) and the economic DECISION are pure
 * (`verifier.ts`, `grant.ts`); this module wires them to the `PurchaseStore`.
 */
import type { IapGrant, IapValidateRequest, IapValidateResponse, StoreCatalogResponse } from "@songmoney/contracts";
import { loadIapConfig } from "./config.js";
import { createReceiptVerifier, type ReceiptVerifier } from "./verifier.js";
import { decideIapOutcome, grantForProduct, toStoreProduct, type TokenProductRow } from "./grant.js";
import { supabasePurchaseStore, type PurchaseStore } from "./store.js";
import { readWallet } from "../wallet/service.js";

/** GET /iap/products — the active store catalog. */
export async function getStoreCatalog(store: PurchaseStore = supabasePurchaseStore): Promise<StoreCatalogResponse> {
  const rows = await store.listActiveProducts();
  return { products: rows.map(toStoreProduct) };
}

function invalid(req: IapValidateRequest): IapValidateResponse {
  return {
    valid: false,
    result: "invalid",
    product_id: req.product_id,
    transaction_id: req.transaction_id,
    purchase_id: null,
    granted: null,
    wallet: null,
  };
}

/** Apply a verified product grant to the right bucket (idempotent). */
async function applyGrant(
  store: PurchaseStore,
  userId: string,
  product: TokenProductRow,
  purchaseId: string,
  transactionId: string,
): Promise<IapGrant> {
  if (product.entitlement) {
    await store.grantEntitlement({ userId, entitlement: product.entitlement, purchaseId });
  } else if (product.kind && product.token_amount) {
    await store.creditTokens({ userId, kind: product.kind, amount: product.token_amount, transactionId, purchaseId });
  }
  return grantForProduct(product);
}

export async function validateAndGrant(
  userId: string,
  req: IapValidateRequest,
  deps: { store?: PurchaseStore; verifier?: ReceiptVerifier } = {},
): Promise<IapValidateResponse> {
  const store = deps.store ?? supabasePurchaseStore;
  const verifier = deps.verifier ?? createReceiptVerifier(loadIapConfig());

  const product = await store.findProductByAppleId(req.product_id);
  if (!product) return invalid(req);

  const verified = await verifier.verify({
    product_id: req.product_id,
    transaction_id: req.transaction_id,
    original_transaction_id: req.original_transaction_id ?? null,
    signed_transaction: req.signed_transaction ?? null,
    receipt_data: req.receipt_data ?? null,
    environment: req.environment,
  });

  const existing = await store.findPurchaseByTransaction(req.transaction_id);
  const outcome = decideIapOutcome(verified, existing);

  if (outcome.result === "invalid") return invalid(req);

  if (outcome.result === "refunded" || outcome.result === "revoked") {
    await store.reversePurchase({ userId, transactionId: req.transaction_id, status: outcome.result, product });
    return {
      valid: true,
      result: outcome.result,
      product_id: req.product_id,
      transaction_id: req.transaction_id,
      purchase_id: existing?.id ?? null,
      granted: null,
      wallet: null,
    };
  }

  if (outcome.result === "duplicate") {
    return {
      valid: true,
      result: "duplicate",
      product_id: req.product_id,
      transaction_id: req.transaction_id,
      purchase_id: existing?.id ?? null,
      granted: null,
      wallet: null,
    };
  }

  // granted: record the purchase, then credit idempotently.
  const recorded = await store.recordVerifiedPurchase({
    userId,
    productId: req.product_id,
    transactionId: req.transaction_id,
    originalTransactionId: verified.original_transaction_id,
    rawReceipt: { environment: verified.environment },
  });
  const granted = await applyGrant(store, userId, product, recorded.purchase_id, req.transaction_id);
  const wallet = await readWallet(userId);

  return {
    valid: true,
    result: "granted",
    product_id: req.product_id,
    transaction_id: req.transaction_id,
    purchase_id: recorded.purchase_id,
    granted,
    wallet,
  };
}
