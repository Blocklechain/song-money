/**
 * Phase-3 economy/catalog contract tests (SPEC §8, §10). Validates the schema
 * shapes parse the intended inputs and reject malformed ones. Pure schema
 * checks — no DB, no network.
 */
import { describe, it, expect } from "vitest";
import {
  CatalogQuery,
  CatalogSong,
  IapValidateRequest,
  StoreProduct,
  UnlockRequest,
  WalletBalance,
} from "../src/index.js";

const UUID = "11111111-1111-4111-8111-111111111111";

describe("CatalogQuery (SPEC §8)", () => {
  it("applies defaults (trending, limit 20)", () => {
    const q = CatalogQuery.parse({});
    expect(q.sort).toBe("trending");
    expect(q.limit).toBe(20);
  });

  it("coerces query-string booleans strictly ('false' → false)", () => {
    const q = CatalogQuery.parse({ free_to_unlock: "false", unlocked: "true" });
    expect(q.free_to_unlock).toBe(false);
    expect(q.unlocked).toBe(true);
  });

  it("coerces a numeric limit and clamps the max at 50", () => {
    expect(CatalogQuery.parse({ limit: "10" }).limit).toBe(10);
    expect(CatalogQuery.safeParse({ limit: "9999" }).success).toBe(false);
  });
});

describe("CatalogSong (SPEC §8)", () => {
  it("accepts a well-formed card", () => {
    const card = CatalogSong.parse({
      song_id: UUID,
      title: "Neon Pulse",
      artist: { artist_id: UUID, display_name: "Aurora" },
      difficulties: ["easy", "medium", "hard"],
      popularity: { tier: "rising", score: 42, unique_players: 17 },
      unlock: { unlocked: false },
      visualizer_mode: "bars",
    });
    expect(card.unlock.source).toBeNull();
    expect(card.cover_url).toBeNull();
    expect(card.popularity.tier).toBe("rising");
  });

  it("rejects a popularity score above 100", () => {
    const bad = CatalogSong.safeParse({
      song_id: UUID,
      title: "x",
      artist: { artist_id: UUID, display_name: "a" },
      difficulties: [],
      popularity: { tier: "hot", score: 101, unique_players: 0 },
      unlock: { unlocked: false },
      visualizer_mode: "bars",
    });
    expect(bad.success).toBe(false);
  });
});

describe("UnlockRequest (SPEC §10)", () => {
  it("requires a uuid song id", () => {
    expect(UnlockRequest.safeParse({ song_id: UUID }).success).toBe(true);
    expect(UnlockRequest.safeParse({ song_id: "nope" }).success).toBe(false);
  });
});

describe("WalletBalance (SPEC §10)", () => {
  it("keeps free and purchased separate and non-negative", () => {
    const w = WalletBalance.parse({ kind: "unlock", free_balance: 100, purchased_balance: 0, total: 100 });
    expect(w.free_balance).toBe(100);
    expect(WalletBalance.safeParse({ kind: "unlock", free_balance: -1, purchased_balance: 0, total: 0 }).success).toBe(
      false,
    );
  });
});

describe("StoreProduct (SPEC §10)", () => {
  it("models a token product and an entitlement product", () => {
    const tokens = StoreProduct.parse({
      sku: "unlock_token_10",
      apple_product_id: "song.money.alienbeing.tokens.unlock.10",
      kind: "unlock",
      token_amount: 10,
      price_usd_cents: 100,
      price_display: "$1.00",
      title: "10 Unlock Tokens",
      description: "Unlock 10 songs.",
      active: true,
    });
    expect(tokens.entitlement).toBeNull();

    const ent = StoreProduct.parse({
      sku: "super_upload",
      apple_product_id: "song.money.alienbeing.entitlement.super_upload",
      entitlement: "super_upload",
      price_usd_cents: 1999,
      price_display: "$19.99",
      title: "Super Upload",
      description: "Bulk-publish your catalog.",
      active: true,
    });
    expect(ent.kind).toBeNull();
    expect(ent.token_amount).toBeNull();
  });
});

describe("IapValidateRequest (SPEC §10)", () => {
  it("requires a signed transaction or a receipt", () => {
    expect(
      IapValidateRequest.safeParse({
        product_id: "song.money.alienbeing.tokens.unlock.10",
        transaction_id: "2000000000000001",
      }).success,
    ).toBe(false);

    expect(
      IapValidateRequest.safeParse({
        product_id: "song.money.alienbeing.tokens.unlock.10",
        transaction_id: "2000000000000001",
        signed_transaction: "eyJ...jws",
      }).success,
    ).toBe(true);
  });

  it("defaults the platform to apple", () => {
    const r = IapValidateRequest.parse({
      product_id: "p",
      transaction_id: "t",
      receipt_data: "base64==",
    });
    expect(r.platform).toBe("apple");
  });
});
