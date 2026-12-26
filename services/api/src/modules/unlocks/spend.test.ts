/**
 * Unlock-spend rule tests (SPEC §23: token spending, unlock persistence).
 * Pure — no DB.
 */
import { describe, it, expect } from "vitest";
import type { WalletBalance } from "@songmoney/contracts";
import { applyUnlockDebit, canSpendUnlock, chooseSpendSource, unlockIdempotencyKey } from "./spend.js";

function bal(free: number, purchased: number): WalletBalance {
  return { kind: "unlock", free_balance: free, purchased_balance: purchased, total: free + purchased };
}

describe("canSpendUnlock", () => {
  it("needs at least one token", () => {
    expect(canSpendUnlock(bal(0, 0))).toBe(false);
    expect(canSpendUnlock(bal(1, 0))).toBe(true);
    expect(canSpendUnlock(bal(0, 1))).toBe(true);
  });
});

describe("chooseSpendSource", () => {
  it("draws from free first, then purchased", () => {
    expect(chooseSpendSource(bal(100, 0))).toBe("free");
    expect(chooseSpendSource(bal(0, 10))).toBe("purchased");
    expect(chooseSpendSource(bal(1, 10))).toBe("free");
  });
});

describe("applyUnlockDebit", () => {
  it("debits the chosen bucket and recomputes total", () => {
    expect(applyUnlockDebit(bal(100, 0), "free")).toEqual(bal(99, 0));
    expect(applyUnlockDebit(bal(0, 10), "purchased")).toEqual(bal(0, 9));
  });
});

describe("unlockIdempotencyKey", () => {
  it("is deterministic per user+song (replays never re-charge)", () => {
    expect(unlockIdempotencyKey("u1", "s1")).toBe("unlock_consume:u1:s1");
    expect(unlockIdempotencyKey("u1", "s1")).toBe(unlockIdempotencyKey("u1", "s1"));
    expect(unlockIdempotencyKey("u1", "s2")).not.toBe(unlockIdempotencyKey("u1", "s1"));
  });
});
