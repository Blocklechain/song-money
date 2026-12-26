/**
 * IAP persistence seam (SPEC §10). The `PurchaseStore` interface isolates every
 * DB touch the IAP flow needs — products, the purchase ledger, token credits,
 * entitlement grants/revocations — so `service.ts` is pure orchestration and a
 * build agent can swap the backing store. `supabasePurchaseStore` is the
 * service-role implementation; all balance math runs through the
 * `token_tx_apply()` trigger + the `token_accounts` CHECK, never in JS.
 */
import { AppError } from "@songmoney/shared";
import { db } from "../../db.js";
import type { TokenProductRow } from "./grant.js";
import { purchaseIdempotencyKey } from "./grant.js";

export interface PurchaseRow {
  id: string;
  status: "pending" | "verified" | "refunded" | "revoked";
}

export interface RecordedPurchase {
  purchase_id: string;
}

export interface PurchaseStore {
  listActiveProducts(): Promise<TokenProductRow[]>;
  findProductByAppleId(appleProductId: string): Promise<TokenProductRow | null>;
  findPurchaseByTransaction(transactionId: string): Promise<PurchaseRow | null>;
  /** Insert (or upsert to `verified`) the purchase row; returns its id. */
  recordVerifiedPurchase(input: {
    userId: string;
    productId: string;
    transactionId: string;
    originalTransactionId: string | null;
    rawReceipt: unknown;
  }): Promise<RecordedPurchase>;
  /** Credit purchased tokens idempotently (keyed by the Apple transaction). */
  creditTokens(input: {
    userId: string;
    kind: "upload" | "unlock";
    amount: number;
    transactionId: string;
    purchaseId: string;
  }): Promise<void>;
  /** Grant a durable entitlement idempotently (UNIQUE(user, entitlement)). */
  grantEntitlement(input: { userId: string; entitlement: "super_upload"; purchaseId: string }): Promise<void>;
  /** Mark a purchase refunded/revoked and reverse its grant. */
  reversePurchase(input: {
    userId: string;
    transactionId: string;
    status: "refunded" | "revoked";
    product: TokenProductRow;
  }): Promise<void>;
}

const PRODUCT_COLS = "sku, apple_product_id, kind, entitlement, token_amount, price_usd_cents, active";

function isUniqueViolation(error: { code?: string } | null): boolean {
  return error?.code === "23505";
}

export const supabasePurchaseStore: PurchaseStore = {
  async listActiveProducts() {
    const { data, error } = await db().from("token_products").select(PRODUCT_COLS).eq("active", true).order("sku");
    if (error) throw AppError.internal(`product list failed: ${error.message}`);
    return (data ?? []) as TokenProductRow[];
  },

  async findProductByAppleId(appleProductId) {
    const { data, error } = await db()
      .from("token_products")
      .select(PRODUCT_COLS)
      .eq("apple_product_id", appleProductId)
      .eq("active", true)
      .maybeSingle();
    if (error) throw AppError.internal(`product read failed: ${error.message}`);
    return (data as TokenProductRow | null) ?? null;
  },

  async findPurchaseByTransaction(transactionId) {
    const { data, error } = await db()
      .from("purchase_transactions")
      .select("id, status")
      .eq("transaction_id", transactionId)
      .maybeSingle();
    if (error) throw AppError.internal(`purchase read failed: ${error.message}`);
    return (data as PurchaseRow | null) ?? null;
  },

  async recordVerifiedPurchase({ userId, productId, transactionId, originalTransactionId, rawReceipt }) {
    const { data, error } = await db()
      .from("purchase_transactions")
      .upsert(
        {
          user_id: userId,
          platform: "apple",
          product_id: productId,
          transaction_id: transactionId,
          original_transaction_id: originalTransactionId,
          status: "verified",
          raw_receipt: rawReceipt ?? null,
        },
        { onConflict: "transaction_id" },
      )
      .select("id")
      .single();
    if (error) throw AppError.internal(`purchase record failed: ${error.message}`);
    return { purchase_id: (data as { id: string }).id };
  },

  async creditTokens({ userId, kind, amount, transactionId, purchaseId }) {
    const { error } = await db().from("token_transactions").insert({
      user_id: userId,
      kind,
      source: "purchased",
      reason: "purchase",
      delta: amount,
      balance_after: 0, // overwritten by token_tx_apply()
      idempotency_key: purchaseIdempotencyKey(transactionId),
      reference_id: purchaseId,
    });
    // A duplicate key means the credit already landed — idempotent, not an error.
    if (error && !isUniqueViolation(error)) throw AppError.internal(`token credit failed: ${error.message}`);
  },

  async grantEntitlement({ userId, entitlement, purchaseId }) {
    const { error } = await db()
      .from("purchase_entitlements")
      .insert({ user_id: userId, entitlement, purchase_id: purchaseId, active: true });
    if (error && !isUniqueViolation(error)) throw AppError.internal(`entitlement grant failed: ${error.message}`);
  },

  async reversePurchase({ transactionId, status }) {
    // Status update + the reversal it drives (deactivate the entitlement OR
    // insert the negative refund/revocation ledger row) run in ONE transaction
    // via the SECURITY DEFINER RPC (migration 0006), so a mid-way failure can
    // never split them. The RPC derives user + product from the purchase row and
    // is idempotent on `<reason>:<transaction_id>`.
    const { error } = await db().rpc("reverse_purchase", {
      p_transaction_id: transactionId,
      p_status: status,
    });
    if (error) throw AppError.internal(`purchase reverse failed: ${error.message}`);
  },
};
