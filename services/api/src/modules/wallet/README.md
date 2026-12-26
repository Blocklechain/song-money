# `wallet` module (SPEC §10)

The token wallet, mounted at `/wallet`. Reports the caller's
**server-authoritative** balances — free vs purchased kept separate, per token
kind — plus durable entitlements. Never derived from a client value.

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/wallet` | bearer | The caller's `WalletResponse` (upload + unlock balances, entitlements) |

Shapes: `@songmoney/contracts` → `WalletResponse`, `WalletBalance`,
`WalletEntitlement`.

## Shared service

`service.ts` is imported by the `unlocks`, `iap` and `entitlements` modules to
return an up-to-date wallet after a balance change:

- `readWallet(userId)` — full state (both kinds + entitlements).
- `readWalletBalance(userId, kind)` — one kind's balance.
- `toWalletBalance(kind, free, purchased)` — PURE free/purchased/total shaping.

Balances read `token_accounts` (maintained atomically by the `token_tx_apply()`
trigger — see `0001_init.sql`); entitlements read `purchase_entitlements`. Spend
always draws the **free** bucket before the refundable **purchased** bucket.

## Tests (SPEC §23)

- `service.behavior.test.ts` — drives the real `readWallet` /
  `readWalletBalance` / `readEntitlements` against the in-memory DB fake:
  free-vs-purchased kept separate per kind, derived totals, a fully-zeroed wallet
  for a brand-new account (no implicit credit), entitlement mapping, and reads
  scoped to the caller (another user's balances never leak).

## `fake-db.ts` (test-only)

A migration-faithful in-memory stand-in for the Supabase/Postgres client,
modelling the `token_tx_apply()` trigger, the `>= 0` CHECK, and the UNIQUE
constraints on `token_transactions` / `player_song_unlocks` (SQLSTATEs 23505 /
23514). It lets the wallet and unlock behaviour tests exercise the real service
code with no Postgres and no cloud credentials. It is **never** wired into a
running service — a test helper, not a dev adapter for product behaviour.
