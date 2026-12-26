# song.money Rhythm — Token Economy (SPEC §10)

Authoritative description of the Phase-3 economy: token kinds, free grants,
spend-on-publish, unlock permanence, the purchase → verify → grant path, and the
super-upload entitlement. **All digital purchases are Apple IAP only — no crypto,
no external payment path, no cash payouts.**

## Golden rules

1. **Server-authoritative.** Balances live in `token_accounts`; a client balance
   or "purchase succeeded" flag is never trusted.
2. **Free ≠ purchased.** Each `token_accounts` row tracks `free_balance` and
   `purchased_balance` separately. Promotional grants are never refundable;
   purchased credits are refundable/revocable. Spend draws **free first**.
3. **Immutable, idempotent ledger.** Every balance change is one
   `token_transactions` row. `idempotency_key` is UNIQUE → exactly-once. The
   `token_tx_apply()` trigger derives `balance_after` and the `token_accounts`
   CHECK (`>= 0`) aborts an overdraw. Clients cannot set balances.
4. **No pay-to-win.** Purchases buy only publishing capacity (artists) and song
   unlocks (players). Unlocks never affect scoring or ranking (SPEC §9, §16).

## Token kinds

| Kind | Who | Free grant | Price | Consumed |
|---|---|---|---|---|
| `upload` | artists | **10** on signup | $1.00 = **1** | 1 when a song reaches `published` |
| `unlock` | players | **100** on signup | $1.00 = **10** | 1 per song unlock (permanent) |

## Lifecycle

### 1. Free signup grants
On account creation the auth module inserts one `token_transactions` row per
`free_grant_definitions` row with a deterministic key
`signup_grant:<kind>:<user_id>` (UNIQUE → a retried signup never double-grants).
Credits the **free** bucket. Defined in `0003_seed.sql`; applied by the `auth`
module (SPEC §10, §14).

### 2. Spend on publish (upload tokens)
- At **song create** an upload token is **reserved**, not charged: no ledger row
  is written (`songs/reservations.ts`). Every in-flight song
  (`processing`/`ready`) holds one reservation, so an artist can't start more
  songs than they can publish.
- When a song reaches **`published`**, `entitlements/service.ts::publishSong`
  writes the `publish_consume` debit (key `publish_consume:<song_id>`, UNIQUE →
  once per song) and flips the status.
- **Failed processing never charges.** A failed song releases its reservation
  automatically (it leaves the in-flight set) and no debit is written.

### 3. Unlock permanence (unlock tokens)
`unlocks/service.ts::unlockSong`:
1. If `player_song_unlocks(user, song)` already exists → return
   `already_unlocked`, **no charge**.
2. Else debit one unlock token (key `unlock_consume:<user>:<song>`, UNIQUE) from
   the free bucket first, then insert the permanent unlock row
   (`UNIQUE(user, song)`).

Replays and re-downloads never re-charge; owning the unlock is permanent
regardless of how many times the song is played (SPEC §10).

### 4. Purchase → verify → grant (Apple IAP)
`iap` module. The client completes a StoreKit purchase and POSTs the receipt to
`/iap/validate`:
1. Resolve the `token_products` row by `apple_product_id`.
2. **Verify server-side** through the `ReceiptVerifier` seam (Apple adapter in
   prod; labeled dev sandbox adapter locally). Never trust the client.
3. Decide the outcome (`grant.ts::decideIapOutcome`): `granted` / `duplicate`
   (already applied — deduped by `transaction_id`) / `invalid` / `refunded` /
   `revoked`.
4. On `granted`: upsert `purchase_transactions` (status `verified`), then credit
   the **purchased** bucket (`reason='purchase'`, key `purchase:<transaction_id>`)
   or grant the entitlement — both idempotent.
5. On `refunded`/`revoked`: deactivate the entitlement or post a negative
   `refund`/`revocation` ledger row.

Dedupe is enforced at the DB: `purchase_transactions.transaction_id` UNIQUE and
the ledger `idempotency_key` UNIQUE. A retried or replayed receipt is a no-op.

### 5. Super-upload entitlement — $19.99 (one-time)
Product `super_upload` grants a durable `purchase_entitlements` row
(`UNIQUE(user, entitlement)`), unlocking the **bulk-publish workflow** (upload a
whole catalog, extract metadata, shared visualizer settings, auto-generate all
three difficulties, unified publish with per-track status — SPEC §10, §18).

**Policy decision (default, overridable):** super-upload unlocks the *workflow*
but does **not** waive the per-song upload-token cost — each published song still
consumes one upload token, so "1 token per published song" holds everywhere.
This keeps the entitlement a convenience purchase, not an unlimited-publish
loophole. To change it, edit `entitlements/publish.ts::decidePublishEligibility`
(and the consume step); the `PublishEligibility.consume_via` contract already
expresses both modes.

## Reality gate (SPEC §24)

Real StoreKit purchases need an Apple Developer account + a device, so the IAP
path sits behind a seam: a production `AppleReceiptVerifier` (signature defined;
throws until Apple creds are configured) and a labeled `DevReceiptVerifier` that
accepts only `DEV-SANDBOX.*` receipts and is refused in production. The Phase-3
acceptance — *unlock & play a song; publish with a valid token entitlement* — is
met with the **free signup grants** (100 unlock / 10 upload tokens); no real
purchase is required, and a mock is never substituted for production silently.

## Where it lives

| Concern | Code |
|---|---|
| Balances / entitlements read | `services/api/src/modules/wallet` |
| Unlock spend | `services/api/src/modules/unlocks` |
| Store catalog + IAP verify/grant | `services/api/src/modules/iap` |
| Publish consume + entitlement check | `services/api/src/modules/entitlements` |
| Upload reservation | `services/api/src/modules/songs/reservations.ts` |
| Schema + trigger + seed | `supabase/migrations/0001_init.sql`, `0003_seed.sql` |
| Contracts | `packages/contracts/src/{tokens,entitlements,dto/{wallet,unlocks,store,catalog,entitlements}}.ts` |
