/**
 * Wallet SERVICE behaviour tests (SPEC §10, §23). Drives the real `readWallet` /
 * `readWalletBalance` / `readEntitlements` against the in-memory DB fake to prove
 * the wallet is SERVER-AUTHORITATIVE: balances come only from `token_accounts`
 * (free vs purchased reported SEPARATELY, per kind) and entitlements only from
 * `purchase_entitlements` — never from any client value.
 */
import { vi, describe, it, expect, beforeEach } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { account, makeFakeDb, type FakeDb } from "./fake-db.js";

const h = vi.hoisted(() => ({ current: null as FakeDb | null }));
vi.mock("../../db.js", () => ({
  db: () => h.current as unknown as SupabaseClient,
}));

const { readWallet, readWalletBalance, readEntitlements, toWalletBalance } = await import("./service.js");

const USER = "11111111-1111-1111-1111-111111111111";

beforeEach(() => {
  h.current = null;
});

describe("toWalletBalance (pure)", () => {
  it("keeps free and purchased separate and derives total", () => {
    expect(toWalletBalance("unlock", 3, 4)).toEqual({
      kind: "unlock",
      free_balance: 3,
      purchased_balance: 4,
      total: 7,
    });
  });
});

describe("readWalletBalance", () => {
  it("reports the server-authoritative per-kind balance", async () => {
    h.current = makeFakeDb({ token_accounts: [account(USER, "unlock", 90, 10)] });
    expect(await readWalletBalance(USER, "unlock")).toEqual({
      kind: "unlock",
      free_balance: 90,
      purchased_balance: 10,
      total: 100,
    });
  });

  it("zeroes a kind with no account row (no implicit credit)", async () => {
    h.current = makeFakeDb();
    expect(await readWalletBalance(USER, "upload")).toEqual({
      kind: "upload",
      free_balance: 0,
      purchased_balance: 0,
      total: 0,
    });
  });
});

describe("readEntitlements", () => {
  it("returns durable entitlements with their active flag", async () => {
    h.current = makeFakeDb({
      purchase_entitlements: [
        { user_id: USER, entitlement: "super_upload", active: true, created_at: "2026-01-02T03:04:05.000Z" },
      ],
    });
    expect(await readEntitlements(USER)).toEqual([
      { entitlement: "super_upload", active: true, granted_at: "2026-01-02T03:04:05.000Z" },
    ]);
  });

  it("is empty when the account holds none", async () => {
    h.current = makeFakeDb();
    expect(await readEntitlements(USER)).toEqual([]);
  });
});

describe("readWallet — full economy state", () => {
  it("composes both kinds (free vs purchased) plus entitlements", async () => {
    h.current = makeFakeDb({
      token_accounts: [account(USER, "upload", 10, 2), account(USER, "unlock", 100, 0)],
      purchase_entitlements: [
        { user_id: USER, entitlement: "super_upload", active: true, created_at: "2026-01-02T03:04:05.000Z" },
      ],
    });

    const w = await readWallet(USER);
    expect(w.upload).toEqual({ kind: "upload", free_balance: 10, purchased_balance: 2, total: 12 });
    expect(w.unlock).toEqual({ kind: "unlock", free_balance: 100, purchased_balance: 0, total: 100 });
    expect(w.entitlements).toEqual([
      { entitlement: "super_upload", active: true, granted_at: "2026-01-02T03:04:05.000Z" },
    ]);
    expect(typeof w.updated_at).toBe("string");
  });

  it("returns a fully-zeroed wallet for a brand-new account", async () => {
    h.current = makeFakeDb();
    const w = await readWallet(USER);
    expect(w.upload.total).toBe(0);
    expect(w.unlock.total).toBe(0);
    expect(w.entitlements).toEqual([]);
  });

  it("scopes reads to the caller (another user's balances never leak)", async () => {
    const OTHER = "99999999-9999-9999-9999-999999999999";
    h.current = makeFakeDb({
      token_accounts: [account(OTHER, "unlock", 500, 500)],
    });
    const w = await readWallet(USER);
    expect(w.unlock.total).toBe(0);
  });
});
