/**
 * IAP orchestration tests (SPEC §10, §23: token grants, duplicate purchases).
 *
 * Exercises `validateAndGrant` end-to-end through the REAL dev receipt verifier
 * and an in-memory `PurchaseStore` fake — no Postgres, no Apple. This is the
 * Phase-3 acceptance path proven with a labeled DEV/sandbox receipt (never a
 * faked real purchase):
 *   - a verified dev receipt credits the correct bucket (bucket correctness);
 *   - a duplicate Apple transaction is an idempotent no-op (no double-grant);
 *   - an unknown product and an invalid receipt are both rejected un-granted;
 *   - the super-upload entitlement is granted exactly once.
 *
 * The wallet read that runs after a grant is stubbed (it is the only DB touch in
 * the orchestration that is not behind the injected store).
 */
import { describe, it, expect, vi, beforeEach } from "vitest";
import type { WalletResponse } from "@songmoney/contracts";
import { DevReceiptVerifier, encodeDevReceipt } from "./verifier.js";
import type { PurchaseRow, PurchaseStore, RecordedPurchase } from "./store.js";
import type { TokenProductRow } from "./grant.js";

const EMPTY_WALLET: WalletResponse = {
  upload: { kind: "upload", free_balance: 0, purchased_balance: 0, total: 0 },
  unlock: { kind: "unlock", free_balance: 0, purchased_balance: 0, total: 0 },
  entitlements: [],
  updated_at: "2026-01-01T00:00:00.000Z",
};

// Stub the post-grant wallet read (the only DB touch not behind the store seam).
vi.mock("../wallet/service.js", () => ({
  readWallet: vi.fn(async () => EMPTY_WALLET),
}));

// Import AFTER the mock is registered.
const { validateAndGrant } = await import("./service.js");

const UNLOCK_APPLE_ID = "song.money.alienbeing.tokens.unlock.10";
const SUPER_APPLE_ID = "song.money.alienbeing.entitlement.super_upload";

const unlockProduct: TokenProductRow = {
  sku: "unlock_token_10",
  apple_product_id: UNLOCK_APPLE_ID,
  kind: "unlock",
  entitlement: null,
  token_amount: 10,
  price_usd_cents: 100,
  active: true,
};
const superProduct: TokenProductRow = {
  sku: "super_upload",
  apple_product_id: SUPER_APPLE_ID,
  kind: null,
  entitlement: "super_upload",
  token_amount: null,
  price_usd_cents: 1999,
  active: true,
};

interface CreditCall {
  userId: string;
  kind: "upload" | "unlock";
  amount: number;
  transactionId: string;
}
interface EntitlementCall {
  userId: string;
  entitlement: "super_upload";
}

/** An in-memory PurchaseStore recording every grant for assertions. */
class FakeStore implements PurchaseStore {
  products = new Map<string, TokenProductRow>();
  purchases = new Map<string, PurchaseRow>();
  credits: CreditCall[] = [];
  entitlements: EntitlementCall[] = [];
  reversals: Array<{ transactionId: string; status: "refunded" | "revoked" }> = [];
  private seq = 0;

  listActiveProducts(): Promise<TokenProductRow[]> {
    return Promise.resolve([...this.products.values()].filter((p) => p.active));
  }
  findProductByAppleId(appleProductId: string): Promise<TokenProductRow | null> {
    return Promise.resolve(this.products.get(appleProductId) ?? null);
  }
  findPurchaseByTransaction(transactionId: string): Promise<PurchaseRow | null> {
    return Promise.resolve(this.purchases.get(transactionId) ?? null);
  }
  recordVerifiedPurchase(input: { transactionId: string }): Promise<RecordedPurchase> {
    const existing = this.purchases.get(input.transactionId);
    const id = existing?.id ?? `purchase-${++this.seq}`;
    this.purchases.set(input.transactionId, { id, status: "verified" });
    return Promise.resolve({ purchase_id: id });
  }
  creditTokens(input: { userId: string; kind: "upload" | "unlock"; amount: number; transactionId: string; purchaseId: string }): Promise<void> {
    const { userId, kind, amount, transactionId } = input;
    this.credits.push({ userId, kind, amount, transactionId });
    return Promise.resolve();
  }
  grantEntitlement(input: { userId: string; entitlement: "super_upload"; purchaseId: string }): Promise<void> {
    this.entitlements.push({ userId: input.userId, entitlement: input.entitlement });
    return Promise.resolve();
  }
  reversePurchase(input: { transactionId: string; status: "refunded" | "revoked" }): Promise<void> {
    this.reversals.push({ transactionId: input.transactionId, status: input.status });
    const row = this.purchases.get(input.transactionId);
    if (row) this.purchases.set(input.transactionId, { ...row, status: input.status });
    return Promise.resolve();
  }
}

const verifier = new DevReceiptVerifier();

function devReq(appleProductId: string, transactionId: string, revocation?: "refunded" | "revoked") {
  return {
    platform: "apple" as const,
    product_id: appleProductId,
    transaction_id: transactionId,
    signed_transaction: encodeDevReceipt({ product_id: appleProductId, transaction_id: transactionId, revocation }),
  };
}

describe("validateAndGrant (SPEC §10 verify → idempotent grant)", () => {
  let store: FakeStore;
  beforeEach(() => {
    store = new FakeStore();
    store.products.set(UNLOCK_APPLE_ID, unlockProduct);
    store.products.set(SUPER_APPLE_ID, superProduct);
  });

  it("dev-receipt verify → grant credits the PURCHASED unlock bucket (+10)", async () => {
    const res = await validateAndGrant("user-1", devReq(UNLOCK_APPLE_ID, "txn-1"), { store, verifier });

    expect(res.valid).toBe(true);
    expect(res.result).toBe("granted");
    expect(res.granted).toEqual({ kind: "unlock", token_amount: 10, entitlement: null });
    expect(res.purchase_id).toBeTruthy();
    // Bucket correctness: exactly one +10 unlock credit for this transaction.
    expect(store.credits).toEqual([{ userId: "user-1", kind: "unlock", amount: 10, transactionId: "txn-1" }]);
    expect(store.entitlements).toHaveLength(0);
    expect(store.purchases.get("txn-1")?.status).toBe("verified");
  });

  it("dedupes an already-verified transaction (idempotent — no second credit)", async () => {
    await validateAndGrant("user-1", devReq(UNLOCK_APPLE_ID, "txn-dup"), { store, verifier });
    const second = await validateAndGrant("user-1", devReq(UNLOCK_APPLE_ID, "txn-dup"), { store, verifier });

    expect(second.result).toBe("duplicate");
    expect(second.valid).toBe(true);
    expect(second.granted).toBeNull();
    // Still only the first credit landed.
    expect(store.credits).toHaveLength(1);
  });

  it("rejects an unknown product WITHOUT granting", async () => {
    const res = await validateAndGrant("user-1", devReq("song.money.alienbeing.unknown", "txn-x"), { store, verifier });

    expect(res.valid).toBe(false);
    expect(res.result).toBe("invalid");
    expect(res.granted).toBeNull();
    expect(store.credits).toHaveLength(0);
    expect(store.entitlements).toHaveLength(0);
    expect(store.purchases.size).toBe(0);
  });

  it("rejects an invalid receipt (non-dev / unmarked) WITHOUT granting", async () => {
    const res = await validateAndGrant(
      "user-1",
      { platform: "apple", product_id: UNLOCK_APPLE_ID, transaction_id: "txn-bad", receipt_data: "cmVhbA==" },
      { store, verifier },
    );

    expect(res.valid).toBe(false);
    expect(res.result).toBe("invalid");
    expect(store.credits).toHaveLength(0);
    expect(store.purchases.size).toBe(0);
  });

  it("sets the super-upload entitlement exactly once (not a token credit)", async () => {
    const first = await validateAndGrant("artist-1", devReq(SUPER_APPLE_ID, "txn-super"), { store, verifier });
    expect(first.result).toBe("granted");
    expect(first.granted).toEqual({ kind: null, token_amount: null, entitlement: "super_upload" });
    expect(store.entitlements).toEqual([{ userId: "artist-1", entitlement: "super_upload" }]);
    expect(store.credits).toHaveLength(0);

    // A replay of the same Apple transaction must not grant it again.
    const second = await validateAndGrant("artist-1", devReq(SUPER_APPLE_ID, "txn-super"), { store, verifier });
    expect(second.result).toBe("duplicate");
    expect(store.entitlements).toHaveLength(1);
  });

  it("reverses (not grants) a refunded transaction", async () => {
    const res = await validateAndGrant("user-1", devReq(UNLOCK_APPLE_ID, "txn-refund", "refunded"), { store, verifier });

    expect(res.valid).toBe(true);
    expect(res.result).toBe("refunded");
    expect(res.granted).toBeNull();
    expect(store.credits).toHaveLength(0);
    expect(store.reversals).toEqual([{ transactionId: "txn-refund", status: "refunded" }]);
  });
});
