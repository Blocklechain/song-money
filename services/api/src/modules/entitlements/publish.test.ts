/**
 * Publish token-rule tests (SPEC §23: token spending; SPEC §10 publish policy).
 * Pure — no DB.
 */
import { describe, it, expect } from "vitest";
import type { WalletBalance } from "@songmoney/contracts";
import { chooseUploadSpendSource, decidePublishEligibility, publishIdempotencyKey } from "./publish.js";

function bal(free: number, purchased: number): WalletBalance {
  return { kind: "upload", free_balance: free, purchased_balance: purchased, total: free + purchased };
}

describe("decidePublishEligibility", () => {
  it("allows publishing when a token is available and reports it will be consumed", () => {
    const e = decidePublishEligibility({ songId: "s1", uploadBalance: bal(10, 0), hasSuperUpload: false, alreadyPublished: false });
    expect(e.can_publish).toBe(true);
    expect(e.requires_token).toBe(true);
    expect(e.consume_via).toBe("upload_token");
    expect(e.reason).toBeNull();
  });

  it("blocks publishing with no tokens", () => {
    const e = decidePublishEligibility({ songId: "s1", uploadBalance: bal(0, 0), hasSuperUpload: false, alreadyPublished: false });
    expect(e.can_publish).toBe(false);
    expect(e.consume_via).toBe("none");
    expect(e.reason).toBe("insufficient_upload_tokens");
  });

  it("super-upload does NOT waive the per-song token cost (SPEC §10 policy)", () => {
    const e = decidePublishEligibility({ songId: "s1", uploadBalance: bal(1, 0), hasSuperUpload: true, alreadyPublished: false });
    expect(e.has_super_upload).toBe(true);
    expect(e.requires_token).toBe(true);
    expect(e.consume_via).toBe("upload_token");
  });

  it("is an idempotent no-op when already published", () => {
    const e = decidePublishEligibility({ songId: "s1", uploadBalance: bal(0, 0), hasSuperUpload: false, alreadyPublished: true });
    expect(e.can_publish).toBe(true);
    expect(e.requires_token).toBe(false);
    expect(e.consume_via).toBe("none");
  });
});

describe("chooseUploadSpendSource", () => {
  it("draws from free first", () => {
    expect(chooseUploadSpendSource(bal(10, 0))).toBe("free");
    expect(chooseUploadSpendSource(bal(0, 3))).toBe("purchased");
  });
});

describe("publishIdempotencyKey", () => {
  it("is deterministic per song (one token per published song)", () => {
    expect(publishIdempotencyKey("s1")).toBe("publish_consume:s1");
  });
});
