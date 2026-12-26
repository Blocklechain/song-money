/**
 * Receipt-verifier seam tests (SPEC §10, §24). The dev adapter accepts only
 * clearly-marked sandbox receipts; the Apple adapter is a labeled stub; and the
 * factory refuses the dev adapter in production.
 */
import { describe, it, expect } from "vitest";
import {
  AppleReceiptVerifier,
  DevReceiptVerifier,
  createReceiptVerifier,
  encodeDevReceipt,
  parseDevReceipt,
} from "./verifier.js";
import type { IapVerifierConfig } from "./config.js";

const devConfig: IapVerifierConfig = {
  verifier: "dev",
  isProduction: false,
  appleConfigured: false,
  apple: { bundleId: null, issuerId: null, keyId: null, privateKey: null, environment: "sandbox" },
};

describe("parseDevReceipt / encodeDevReceipt", () => {
  it("round-trips a dev sandbox receipt", () => {
    const token = encodeDevReceipt({ product_id: "p", transaction_id: "t" });
    expect(token.startsWith("DEV-SANDBOX.")).toBe(true);
    expect(parseDevReceipt(token)).toMatchObject({ product_id: "p", transaction_id: "t" });
  });
  it("rejects non-dev tokens", () => {
    expect(parseDevReceipt("eyJreal.jws")).toBeNull();
    expect(parseDevReceipt(null)).toBeNull();
  });
});

describe("DevReceiptVerifier", () => {
  const v = new DevReceiptVerifier();

  it("verifies a matching sandbox receipt", async () => {
    const signed_transaction = encodeDevReceipt({ product_id: "p", transaction_id: "t" });
    const r = await v.verify({ product_id: "p", transaction_id: "t", signed_transaction });
    expect(r.valid).toBe(true);
    expect(r.environment).toBe("sandbox");
  });

  it("rejects a receipt whose ids do not match the request", async () => {
    const signed_transaction = encodeDevReceipt({ product_id: "p", transaction_id: "OTHER" });
    const r = await v.verify({ product_id: "p", transaction_id: "t", signed_transaction });
    expect(r.valid).toBe(false);
  });

  it("rejects a non-dev receipt (never fakes a real purchase)", async () => {
    const r = await v.verify({ product_id: "p", transaction_id: "t", receipt_data: "cmVhbA==" });
    expect(r.valid).toBe(false);
  });

  it("surfaces a reversal marker", async () => {
    const signed_transaction = encodeDevReceipt({ product_id: "p", transaction_id: "t", revocation: "refunded" });
    const r = await v.verify({ product_id: "p", transaction_id: "t", signed_transaction });
    expect(r.revocation).toBe("refunded");
  });
});

describe("AppleReceiptVerifier", () => {
  it("throws a labeled not-configured error (no silent mock)", async () => {
    const v = new AppleReceiptVerifier(devConfig);
    await expect(v.verify({ product_id: "p", transaction_id: "t", signed_transaction: "x" })).rejects.toThrow(
      /not configured/i,
    );
  });
});

describe("createReceiptVerifier", () => {
  it("returns the dev adapter outside production", () => {
    expect(createReceiptVerifier(devConfig).name).toBe("dev-sandbox");
  });
  it("refuses the dev adapter in production", () => {
    expect(() => createReceiptVerifier({ ...devConfig, isProduction: true })).toThrow(/forbidden/i);
  });
  it("returns the Apple adapter when requested", () => {
    expect(createReceiptVerifier({ ...devConfig, verifier: "apple" }).name).toBe("apple");
  });
});
