# `scripts/store` — the Godot StoreKit bridge seam (SPEC §10, §17)

The **IAP bridge** the client uses to turn a chosen product into a **receipt** the
**server** verifies. One interface, two adapters, chosen by platform/flag:

```
StoreKitBridge                       # class_name — the seam (abstract)
├─ list_products(ids) -> [StoreKitProduct]
├─ purchase(apple_product_id) -> PurchaseResult   # .transaction is a receipt, NOT a grant
├─ restore() -> [StoreKitTransaction]             # durable (non-consumable) entitlements
├─ is_available() / provider_name()
└─ static create({force?: "dev"|"apple"}) -> StoreKitBridge
```

Value types: `StoreKitProduct` (platform storefront descriptor) and
`StoreKitTransaction` (receipt carrier; `to_validate_body()` builds the
`IapValidateRequest` for `POST /iap/validate`).

## Non-negotiable: the client never grants anything (SPEC §10)

The bridge only ever **obtains a receipt**. `PurchaseResult.ok` means *"StoreKit
returned a transaction"* — it does **not** mean the purchase is granted. The only
trusted outcome is what the server's `ReceiptVerifier` returns from
`POST /iap/validate`. Balances are server-authoritative; a client success flag is
never trusted. All digital purchases are **Apple IAP only** — no crypto, no
external payment path, no cash payout.

## Two adapters

### `DevStoreKitBridge` — local dev / sandbox (clearly labelled)
`provider_name() == "dev-sandbox"`, `is_available() == true`. Simulates a
storefront and yields `DEV-SANDBOX.<base64url(json)>` sandbox transactions that
the **dev server verifier** (`services/api/src/modules/iap/verifier.ts`,
`DevReceiptVerifier`) accepts. The base64url encoding matches Node's
`Buffer.from(b64, "base64url")` exactly, so a dev receipt round-trips to the
server. It **cannot** produce a real Apple grant — it only lets the full
`purchase → /iap/validate → wallet-refresh` loop run locally without Apple, so the
Phase-3 acceptance is met with **free-grant tokens / dev receipts, never real
money**. Never compiled into a production store build.

### `AppleStoreKitBridge` — production StoreKit (REAL path, present + selected on device)
`provider_name() == "apple-storekit"`. This is the **real adapter** and is the one
`StoreKitBridge.create()` returns on iOS (`OS.has_feature("ios")`). Its
`list_products` / `purchase` / `restore` are **implemented** and drive the native
iOS StoreKit 2 plugin singleton (`SongMoneyStoreKit`) — they are **coroutines**
(real StoreKit is async) that await the plugin's terminal result and map it to the
client value types. `is_available()` is `true` only when that plugin singleton is
present; until then every call returns an **honest empty/failed** result (never a
silent mock, never a fabricated Apple success — SPEC §10). Exercising a real
purchase still needs an Apple Developer account, App Store Connect products, and a
device — the reality gate — but the GDScript side no longer stubs out; only the
native plugin remains to be wired.

**Native plugin contract** (each signal emits a single `Dictionary` so `await`
resolves to one value; the plugin MUST always emit a terminal result):

| call | signal | payload |
|---|---|---|
| `request_products(ids: PackedStringArray)` | `products_result(Dictionary)` | `{ ok, error, products:[{product_id, display_name, description, display_price, type("consumable"\|"non_consumable"), price_cents}] }` |
| `purchase(product_id: String)` | `purchase_result(Dictionary)` | `{ status("success"\|"cancelled"\|"pending"\|"failed"), error, transaction:{product_id, transaction_id, original_transaction_id, jws(StoreKit 2 JWS), environment("Production"\|"Sandbox")} }` |
| `restore()` (wraps `AppStore.sync()`) | `restore_result(Dictionary)` | `{ ok, error, transactions:[<transaction>, …] }` |

Only `status:"success"` **with a non-empty `jws`** yields a transaction; a cancel is
`user_cancelled()`; `pending` (Ask-to-Buy / SCA) and `failed` are errors, never grants.

### Local sandbox testing (no App Store Connect)
`apps/game/ios/songmoney-rhythm.storekit` enumerates the three real products (the
server catalog's Apple ids from `supabase/migrations/0003_seed.sql`) at Apple test
pricing ($1.00 upload, $1.00 unlock-10, $19.99 super-upload). Attach it to the Xcode
scheme (Run → Options → StoreKit Configuration) to test the StoreKit UI on the
simulator **before** any App Store Connect product exists. It is a local testing
aid only — the **server** still verifies every receipt and decides every grant.

## Wiring real StoreKit (Apple/device-GATED — does NOT run in this repo)

1. **Products in App Store Connect.** Create the in-app purchases keyed by the
   Apple product ids the server catalog (`GET /iap/products`,
   `token_products.apple_product_id`) returns — the canonical set seeded in
   `supabase/migrations/0003_seed.sql` and mirrored in the `.storekit` file:
   `song.money.alienbeing.tokens.upload.1` (consumable, $1.00),
   `song.money.alienbeing.tokens.unlock.10` (consumable, $1.00),
   `song.money.alienbeing.entitlement.super_upload` (non-consumable, $19.99).
2. **A Godot iOS StoreKit plugin / GDExtension.** Godot has no built-in StoreKit;
   add an iOS plugin (e.g. a StoreKit 2 wrapper) that registers an Engine
   singleton named `SongMoneyStoreKit` exposing async `request_products(ids)`,
   `purchase(id)`, and `restore()` / `AppStore.sync()`, surfacing each StoreKit 2
   `VerificationResult` as a **signed JWS** string.
3. **Export plugin + capability.** Drop the plugin under
   `apps/game/ios/plugins/<name>/` with its `.gdip`, enable it in the iOS export
   preset, and add the **In-App Purchase** capability to the app id.
4. **`AppleStoreKitBridge` is already implemented (GDScript side).** It maps each
   plugin product dict → `StoreKitProduct` (localized `display_price` from the
   storefront) and each successful transaction's JWS → `StoreKitTransaction`
   (`signed_transaction` = the JWS, `environment` from the plugin). `.userCancelled
   → PurchaseResult.user_cancelled()`; a transaction is returned **only** when the
   plugin reports `status:"success"` with a non-empty `jws`. Nothing to fill here —
   just make the native plugin emit the contract above.
5. **Server verifier.** Set `IAP_VERIFIER=apple` with
   `APPLE_IAP_BUNDLE_ID / APPLE_IAP_ISSUER_ID / APPLE_IAP_KEY_ID /
   APPLE_IAP_PRIVATE_KEY`; the server's `AppleReceiptVerifier` verifies the JWS
   x5c chain (StoreKit 2) with a `verifyReceipt` fallback. `IAP_VERIFIER=dev` is
   forbidden under `NODE_ENV=production`.

Until step 2 lands, `is_available()` stays false and the store UI must not offer a
purchase through the Apple adapter (`Economy.can_purchase()` returns false).

## Relationship to `scripts/economy`

`Economy` (`scripts/economy/`) owns a narrower synchronous `StoreProvider` seam
used for the local DEV/sandbox purchase path. For a **real device** purchase
`Economy.purchase(product)` routes through **this** `StoreKitBridge` (the async
`AppleStoreKitBridge`), selected when `StoreKitBridge.create()` returns the Apple
adapter and it `is_available()`. `Economy.can_purchase()` reflects whichever path
is live. So on device the real StoreKit path is present and selected; in local dev
the labelled dev/sandbox path is the default. Both obey the same rule: receipt in,
server decides — the client never grants anything.

## Tests

`store_bridge_test.gd` runs headless (no Apple, no network). It drives
`dev purchase → sandbox transaction → to_validate_body() → MockApiClient
/iap/validate → granted`, where the mock mirrors the server's `DevReceiptVerifier`
(base64url decode + id match + transaction dedupe). It also asserts the Apple
adapter stays unavailable, the factory never returns a mock on iOS, fabricated
receipts are rejected, replays dedupe, and only non-consumables restore.

```
godot --headless --path apps/game --script res://tests/run_tests.gd
```
