/**
 * IAP grant-decision tests (SPEC §23: token grants, duplicate purchases).
 * Pure — no DB, no Apple.
 */
import { describe, it, expect } from "vitest";
import {
  decideIapOutcome,
  grantForProduct,
  priceDisplay,
  purchaseIdempotencyKey,
  toStoreProduct,
  type TokenProductRow,
} from "./grant.js";
import type { VerifiedTransaction } from "./verifier.js";

const unlockProduct: TokenProductRow = {
  sku: "unlock_token_10",
  apple_product_id: "song.money.alienbeing.tokens.unlock.10",
  kind: "unlock",
  entitlement: null,
  token_amount: 10,
  price_usd_cents: 100,
  active: true,
};
const superProduct: TokenProductRow = {
  sku: "super_upload",
  apple_product_id: "song.money.alienbeing.entitlement.super_upload",
  kind: null,
  entitlement: "super_upload",
  token_amount: null,
  price_usd_cents: 1999,
  active: true,
};

function verified(overrides: Partial<VerifiedTransaction> = {}): VerifiedTransaction {
  return {
    valid: true,
    product_id: "p",
    transaction_id: "t",
    original_transaction_id: null,
    environment: "sandbox",
    revocation: null,
    ...overrides,
  };
}

describe("priceDisplay", () => {
  it("renders USD cents", () => {
    expect(priceDisplay(100)).toBe("$1.00");
    expect(priceDisplay(1999)).toBe("$19.99");
  });
});

describe("toStoreProduct", () => {
  it("maps a token product", () => {
    const p = toStoreProduct(unlockProduct);
    expect(p.kind).toBe("unlock");
    expect(p.token_amount).toBe(10);
    expect(p.entitlement).toBeNull();
    expect(p.price_display).toBe("$1.00");
    expect(p.title).toContain("10");
  });
  it("maps an entitlement product", () => {
    const p = toStoreProduct(superProduct);
    expect(p.entitlement).toBe("super_upload");
    expect(p.kind).toBeNull();
    expect(p.price_display).toBe("$19.99");
  });
});

describe("grantForProduct", () => {
  it("describes a token grant", () => {
    expect(grantForProduct(unlockProduct)).toEqual({ kind: "unlock", token_amount: 10, entitlement: null });
  });
  it("describes an entitlement grant", () => {
    expect(grantForProduct(superProduct)).toEqual({ kind: null, token_amount: null, entitlement: "super_upload" });
  });
});

describe("decideIapOutcome (SPEC §10 dedupe + reversal)", () => {
  it("grants a fresh, valid, first-time purchase", () => {
    expect(decideIapOutcome(verified(), null)).toEqual({ result: "granted", valid: true, applyGrant: true });
  });
  it("dedupes an already-verified transaction (no re-grant)", () => {
    const o = decideIapOutcome(verified(), { status: "verified" });
    expect(o).toEqual({ result: "duplicate", valid: true, applyGrant: false });
  });
  it("re-grants if a prior record is only pending", () => {
    expect(decideIapOutcome(verified(), { status: "pending" }).applyGrant).toBe(true);
  });
  it("reports an invalid receipt", () => {
    expect(decideIapOutcome(verified({ valid: false }), null)).toEqual({
      result: "invalid",
      valid: false,
      applyGrant: false,
    });
  });
  it("reports refunds and revocations without granting", () => {
    expect(decideIapOutcome(verified({ revocation: "refunded" }), { status: "verified" }).result).toBe("refunded");
    expect(decideIapOutcome(verified({ revocation: "revoked" }), { status: "verified" }).result).toBe("revoked");
    expect(decideIapOutcome(verified({ revocation: "refunded" }), null).applyGrant).toBe(false);
  });
});

describe("purchaseIdempotencyKey", () => {
  it("is deterministic per Apple transaction id", () => {
    expect(purchaseIdempotencyKey("2000000001")).toBe("purchase:2000000001");
  });
});
