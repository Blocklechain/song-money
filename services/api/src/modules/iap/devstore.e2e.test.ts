/**
 * Phase-3 DEV-STORE purchase path — integration over the REAL IAP decision code
 * (SPEC §10, §24). Exercises the actual `DevReceiptVerifier`, the pure
 * `decideIapOutcome` / `grantForProduct` / `toStoreProduct`, and the real
 * `PurchaseStore` CONTRACT end-to-end against an in-memory store that enforces
 * the same uniqueness guarantees Postgres does (UNIQUE transaction_id, a
 * one-row-per `purchase:<txid>` credit, UNIQUE(user, entitlement)).
 *
 * This is the "dev purchase -> /iap/validate (dev verifier)" acceptance with no
 * Apple Developer account and no device: the verifier accepts ONLY
 * self-describing `DEV-SANDBOX.*` receipts and never fabricates a real purchase.
 * The server-authoritative DB dedupe (the trigger + CHECK + real constraints) is
 * additionally proven against live Postgres in
 * `tests/e2e/test_e2e_phase3_economy.py`.
 *
 * The orchestration below mirrors `service.ts::validateAndGrant` exactly, minus
 * its final cosmetic `readWallet` (which needs the Supabase client); the balance
 * is read back from the same in-memory store the grant wrote to.
 */
import { describe, it, expect, beforeEach } from "vitest";
import { DevReceiptVerifier, encodeDevReceipt, type ReceiptVerifier } from "./verifier.js";
import {
  decideIapOutcome,
  grantForProduct,
  purchaseIdempotencyKey,
  toStoreProduct,
  type TokenProductRow,
} from "./grant.js";
import type { PurchaseRow, PurchaseStore, RecordedPurchase } from "./store.js";
import type { IapResult } from "@songmoney/contracts";

// --- seed products (byte-equal to supabase/migrations/0003_seed.sql) ---------
const UNLOCK_10: TokenProductRow = {
  sku: "unlock_token_10",
  apple_product_id: "song.money.alienbeing.tokens.unlock.10",
  kind: "unlock",
  entitlement: null,
  token_amount: 10,
  price_usd_cents: 100,
  active: true,
};
const SUPER_UPLOAD: TokenProductRow = {
  sku: "super_upload",
  apple_product_id: "song.money.alienbeing.entitlement.super_upload",
  kind: null,
  entitlement: "super_upload",
  token_amount: null,
  price_usd_cents: 1999,
  active: true,
};

// --- in-memory PurchaseStore (labelled dev adapter; enforces the real guards) -
interface Credit {
  kind: "upload" | "unlock";
  source: "purchased";
  delta: number;
  key: string;
}
class InMemoryPurchaseStore implements PurchaseStore {
  private products = new Map<string, TokenProductRow>();
  purchases = new Map<string, { id: string; userId: string; status: PurchaseRow["status"] }>();
  ledger = new Map<string, Credit>(); // idempotency_key -> credit (UNIQUE)
  entitlements = new Map<string, { active: boolean }>(); // `${user}:${ent}` (UNIQUE)
  private seq = 0;

  constructor(rows: TokenProductRow[]) {
    for (const r of rows) if (r.apple_product_id) this.products.set(r.apple_product_id, r);
  }

  // Server-authoritative balance = sum of applied purchased credits for a kind.
  purchasedBalance(userId: string, kind: "upload" | "unlock"): number {
    let total = 0;
    for (const [, c] of this.ledger) if (c.kind === kind) total += c.delta;
    // (single-user test suite; a per-user ledger key would scope this at scale)
    void userId;
    return total;
  }

  listActiveProducts(): Promise<TokenProductRow[]> {
    return Promise.resolve([...this.products.values()].filter((p) => p.active));
  }
  findProductByAppleId(appleProductId: string): Promise<TokenProductRow | null> {
    return Promise.resolve(this.products.get(appleProductId) ?? null);
  }
  findPurchaseByTransaction(transactionId: string): Promise<PurchaseRow | null> {
    const p = this.purchases.get(transactionId);
    return Promise.resolve(p ? { id: p.id, status: p.status } : null);
  }
  recordVerifiedPurchase(
    input: Parameters<PurchaseStore["recordVerifiedPurchase"]>[0],
  ): Promise<RecordedPurchase> {
    // UNIQUE(transaction_id): upsert to `verified`, keep the same id.
    const existing = this.purchases.get(input.transactionId);
    if (existing) {
      existing.status = "verified";
      return Promise.resolve({ purchase_id: existing.id });
    }
    const id = `pur_${++this.seq}`;
    this.purchases.set(input.transactionId, { id, userId: input.userId, status: "verified" });
    return Promise.resolve({ purchase_id: id });
  }
  creditTokens(input: Parameters<PurchaseStore["creditTokens"]>[0]): Promise<void> {
    const key = purchaseIdempotencyKey(input.transactionId);
    // UNIQUE(idempotency_key): a duplicate credit is a silent no-op.
    if (!this.ledger.has(key)) {
      this.ledger.set(key, { kind: input.kind, source: "purchased", delta: input.amount, key });
    }
    return Promise.resolve();
  }
  grantEntitlement(input: Parameters<PurchaseStore["grantEntitlement"]>[0]): Promise<void> {
    const key = `${input.userId}:${input.entitlement}`;
    if (!this.entitlements.has(key)) this.entitlements.set(key, { active: true }); // UNIQUE(user, ent)
    return Promise.resolve();
  }
  reversePurchase(input: {
    userId: string;
    transactionId: string;
    status: "refunded" | "revoked";
    product: TokenProductRow;
  }): Promise<void> {
    const p = this.purchases.get(input.transactionId);
    if (p) p.status = input.status;
    if (input.product.entitlement) {
      const e = this.entitlements.get(`${input.userId}:${input.product.entitlement}`);
      if (e) e.active = false;
    } else if (input.product.kind && input.product.token_amount) {
      const reason = input.status === "refunded" ? "refund" : "revocation";
      const key = `${reason}:${input.transactionId}`;
      if (!this.ledger.has(key)) {
        this.ledger.set(key, {
          kind: input.product.kind,
          source: "purchased",
          delta: -input.product.token_amount,
          key,
        });
      }
    }
    return Promise.resolve();
  }
}

/**
 * The real orchestration (mirrors service.ts::validateAndGrant minus readWallet).
 * Uses the REAL verifier + REAL decideIapOutcome + REAL grant mapping + the
 * store contract, so the economically-critical path is what's under test.
 */
async function validate(
  store: InMemoryPurchaseStore,
  verifier: ReceiptVerifier,
  userId: string,
  req: { product_id: string; transaction_id: string; signed_transaction?: string; receipt_data?: string },
): Promise<{ result: IapResult; valid: boolean }> {
  const product = await store.findProductByAppleId(req.product_id);
  if (!product) return { result: "invalid", valid: false };

  const verified = await verifier.verify({
    product_id: req.product_id,
    transaction_id: req.transaction_id,
    signed_transaction: req.signed_transaction ?? null,
    receipt_data: req.receipt_data ?? null,
  });
  const existing = await store.findPurchaseByTransaction(req.transaction_id);
  const outcome = decideIapOutcome(verified, existing);

  if (outcome.result === "invalid") return { result: "invalid", valid: false };
  if (outcome.result === "refunded" || outcome.result === "revoked") {
    await store.reversePurchase({ userId, transactionId: req.transaction_id, status: outcome.result, product });
    return { result: outcome.result, valid: true };
  }
  if (outcome.result === "duplicate") return { result: "duplicate", valid: true };

  const recorded = await store.recordVerifiedPurchase({
    userId,
    productId: req.product_id,
    transactionId: req.transaction_id,
    originalTransactionId: verified.original_transaction_id,
    rawReceipt: { environment: verified.environment },
  });
  const grant = grantForProduct(product);
  if (grant.entitlement) {
    await store.grantEntitlement({ userId, entitlement: grant.entitlement, purchaseId: recorded.purchase_id });
  } else if (grant.kind && grant.token_amount) {
    await store.creditTokens({
      userId,
      kind: grant.kind,
      amount: grant.token_amount,
      transactionId: req.transaction_id,
      purchaseId: recorded.purchase_id,
    });
  }
  return { result: "granted", valid: true };
}

describe("Phase-3 dev-store purchase path (real dev verifier + grant decision)", () => {
  let store: InMemoryPurchaseStore;
  const verifier = new DevReceiptVerifier();
  const user = "user-1";

  beforeEach(() => {
    store = new InMemoryPurchaseStore([UNLOCK_10, SUPER_UPLOAD]);
  });

  it("GET /iap/products exposes the seed catalog with display prices", () => {
    const products = [UNLOCK_10, SUPER_UPLOAD].map(toStoreProduct);
    const unlock = products.find((p) => p.sku === "unlock_token_10")!;
    const sup = products.find((p) => p.sku === "super_upload")!;
    expect(unlock.price_display).toBe("$1.00");
    expect(unlock.token_amount).toBe(10);
    expect(sup.price_display).toBe("$19.99");
    expect(sup.entitlement).toBe("super_upload");
  });

  it("a valid dev-sandbox purchase credits the purchased bucket", async () => {
    const txid = "DEV-TXN-1";
    const receipt = encodeDevReceipt({ product_id: UNLOCK_10.apple_product_id!, transaction_id: txid });
    const res = await validate(store, verifier, user, {
      product_id: UNLOCK_10.apple_product_id!,
      transaction_id: txid,
      signed_transaction: receipt,
    });
    expect(res).toEqual({ result: "granted", valid: true });
    expect(store.purchasedBalance(user, "unlock")).toBe(10);
    expect([...store.purchases.values()][0]!.status).toBe("verified");
  });

  it("a duplicate transaction id does NOT double-credit (idempotent)", async () => {
    const txid = "DEV-TXN-DUP";
    const receipt = encodeDevReceipt({ product_id: UNLOCK_10.apple_product_id!, transaction_id: txid });
    const req = { product_id: UNLOCK_10.apple_product_id!, transaction_id: txid, signed_transaction: receipt };

    const first = await validate(store, verifier, user, req);
    const second = await validate(store, verifier, user, req);

    expect(first.result).toBe("granted");
    expect(second.result).toBe("duplicate");
    expect(store.purchasedBalance(user, "unlock")).toBe(10); // credited exactly once
    expect(store.purchases.size).toBe(1);
    expect(store.ledger.size).toBe(1);
  });

  it("a super-upload purchase grants the durable entitlement once", async () => {
    const txid = "DEV-TXN-SUPER";
    const receipt = encodeDevReceipt({ product_id: SUPER_UPLOAD.apple_product_id!, transaction_id: txid });
    const req = { product_id: SUPER_UPLOAD.apple_product_id!, transaction_id: txid, signed_transaction: receipt };

    expect((await validate(store, verifier, user, req)).result).toBe("granted");
    expect(store.entitlements.get(`${user}:super_upload`)).toEqual({ active: true });
    // replay -> duplicate, still exactly one entitlement
    expect((await validate(store, verifier, user, req)).result).toBe("duplicate");
    expect(store.entitlements.size).toBe(1);
  });

  it("an invalid / non-sandbox receipt is rejected with no grant", async () => {
    const res = await validate(store, verifier, user, {
      product_id: UNLOCK_10.apple_product_id!,
      transaction_id: "DEV-TXN-BAD",
      receipt_data: "not-a-dev-sandbox-token",
    });
    expect(res).toEqual({ result: "invalid", valid: false });
    expect(store.purchasedBalance(user, "unlock")).toBe(0);
    expect(store.purchases.size).toBe(0);
  });

  it("a receipt whose ids do not match the request is rejected", async () => {
    // Encoded for a DIFFERENT transaction id than the request claims.
    const receipt = encodeDevReceipt({ product_id: UNLOCK_10.apple_product_id!, transaction_id: "OTHER" });
    const res = await validate(store, verifier, user, {
      product_id: UNLOCK_10.apple_product_id!,
      transaction_id: "DEV-TXN-MISMATCH",
      signed_transaction: receipt,
    });
    expect(res.result).toBe("invalid");
    expect(store.purchasedBalance(user, "unlock")).toBe(0);
  });

  it("a refunded dev receipt reverses the credit", async () => {
    const txid = "DEV-TXN-REFUND";
    // first a clean grant
    const ok = encodeDevReceipt({ product_id: UNLOCK_10.apple_product_id!, transaction_id: txid });
    await validate(store, verifier, user, {
      product_id: UNLOCK_10.apple_product_id!,
      transaction_id: txid,
      signed_transaction: ok,
    });
    expect(store.purchasedBalance(user, "unlock")).toBe(10);

    // Apple later reports the same transaction refunded.
    const refunded = encodeDevReceipt({
      product_id: UNLOCK_10.apple_product_id!,
      transaction_id: txid,
      revocation: "refunded",
    });
    const res = await validate(store, verifier, user, {
      product_id: UNLOCK_10.apple_product_id!,
      transaction_id: txid,
      signed_transaction: refunded,
    });
    expect(res.result).toBe("refunded");
    expect(store.purchasedBalance(user, "unlock")).toBe(0); // +10 then -10
    expect([...store.purchases.values()][0]!.status).toBe("refunded");
  });
});
