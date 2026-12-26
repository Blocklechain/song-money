/**
 * Wallet reads (SPEC §10). Server-authoritative balances composed from
 * `token_accounts` (free vs purchased, per kind) and durable entitlements from
 * `purchase_entitlements`. The pure `toWalletBalance` keeps the free/purchased/
 * total shaping unit-testable; the DB reads are thin wrappers.
 *
 * Reused by the unlocks and iap modules to return an up-to-date wallet after a
 * balance change.
 */
import { AppError } from "@songmoney/shared";
import type { TokenKind, WalletBalance, WalletEntitlement, WalletResponse } from "@songmoney/contracts";
import { db } from "../../db.js";

/** Shape free+purchased into a `WalletBalance` with a derived total (PURE). */
export function toWalletBalance(kind: TokenKind, freeBalance: number, purchasedBalance: number): WalletBalance {
  return {
    kind,
    free_balance: freeBalance,
    purchased_balance: purchasedBalance,
    total: freeBalance + purchasedBalance,
  };
}

/** Read one token kind's balance; zeroed when no account row exists yet. */
export async function readWalletBalance(userId: string, kind: TokenKind): Promise<WalletBalance> {
  const { data, error } = await db()
    .from("token_accounts")
    .select("free_balance, purchased_balance")
    .eq("user_id", userId)
    .eq("kind", kind)
    .maybeSingle();
  if (error) throw AppError.internal(`wallet balance read failed: ${error.message}`);
  return toWalletBalance(kind, data?.free_balance ?? 0, data?.purchased_balance ?? 0);
}

/** Read the caller's durable entitlements. */
export async function readEntitlements(userId: string): Promise<WalletEntitlement[]> {
  const { data, error } = await db()
    .from("purchase_entitlements")
    .select("entitlement, active, created_at")
    .eq("user_id", userId);
  if (error) throw AppError.internal(`entitlements read failed: ${error.message}`);
  return (data ?? []).map((r) => ({
    entitlement: r.entitlement as WalletEntitlement["entitlement"],
    active: Boolean(r.active),
    granted_at: (r.created_at as string | null) ?? null,
  }));
}

/** GET /wallet — full economy state for the caller. */
export async function readWallet(userId: string): Promise<WalletResponse> {
  const [upload, unlock, entitlements] = await Promise.all([
    readWalletBalance(userId, "upload"),
    readWalletBalance(userId, "unlock"),
    readEntitlements(userId),
  ]);
  return {
    upload,
    unlock,
    entitlements,
    updated_at: new Date().toISOString(),
  };
}
