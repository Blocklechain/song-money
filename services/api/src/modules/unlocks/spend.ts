/**
 * PURE unlock-spend rules (SPEC §10). Deterministic, DB-free — unit tested.
 * Spending an unlock token draws from the FREE bucket first so the refundable
 * purchased bucket is preserved as long as possible. Unlocks are permanent, so
 * a replay never spends again (handled by the caller via an existing-unlock
 * check + the unique ledger idempotency key).
 */
import type { TokenSource, WalletBalance } from "@songmoney/contracts";

/** Can the caller afford one unlock token? */
export function canSpendUnlock(balance: WalletBalance): boolean {
  return balance.total >= 1;
}

/** Which bucket a one-token spend draws from (free first, then purchased). */
export function chooseSpendSource(balance: WalletBalance): TokenSource {
  return balance.free_balance > 0 ? "free" : "purchased";
}

/** Deterministic idempotency key for an unlock debit (one per user+song). */
export function unlockIdempotencyKey(userId: string, songId: string): string {
  return `unlock_consume:${userId}:${songId}`;
}

/** Project the balance after a successful one-token debit (for responses). */
export function applyUnlockDebit(balance: WalletBalance, source: TokenSource): WalletBalance {
  const free = source === "free" ? balance.free_balance - 1 : balance.free_balance;
  const purchased = source === "purchased" ? balance.purchased_balance - 1 : balance.purchased_balance;
  return { kind: balance.kind, free_balance: free, purchased_balance: purchased, total: free + purchased };
}
