# `iap` module (SPEC §10)

Apple In-App-Purchase store + **server-side** receipt verification, mounted at
`/iap`. All digital purchases are Apple IAP **only** — no crypto, no external
payment path. A client "purchase succeeded" flag is never trusted; a grant
happens only after server-side verification, and is deduped by Apple
transaction id.

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/iap/products` | — | Active store catalog (`StoreCatalogResponse`) |
| POST | `/iap/validate` | bearer | Verify a StoreKit receipt and grant idempotently (`IapValidateRequest` → `IapValidateResponse`) |

Products (from `token_products`, seeded in `0003_seed.sql`):

| sku | apple_product_id | grant | price |
|---|---|---|---|
| `upload_token_1` | `song.money.alienbeing.tokens.upload.1` | +1 upload token | $1.00 |
| `unlock_token_10` | `song.money.alienbeing.tokens.unlock.10` | +10 unlock tokens | $1.00 |
| `super_upload` | `song.money.alienbeing.entitlement.super_upload` | super-upload entitlement | $19.99 |

## The verification SEAM (reality gate)

Real StoreKit verification needs an Apple Developer / App Store Connect account
and a device, so `verifier.ts` defines a `ReceiptVerifier` interface with two
implementations:

- **`AppleReceiptVerifier`** — PRODUCTION adapter. Its `verify()` **signature**
  is defined; the body must (1) parse+verify the StoreKit 2 JWS
  (`signed_transaction`) x5c chain to Apple's root, or (2) fall back to the
  legacy `verifyReceipt` endpoint, then assert bundle id + product id and map
  refunds/revocations. It **throws a labeled not-configured error** until Apple
  credentials are set — never a silent mock.
- **`DevReceiptVerifier`** — labeled DEV adapter. Accepts only
  `DEV-SANDBOX.<base64url(json)>` receipts whose encoded ids match the request,
  reports `environment: "sandbox"`, and is **refused under
  `NODE_ENV=production`**. This is how local testing and the FREE-GRANT-based
  Phase-3 acceptance exercise the flow without Apple. Build a dev receipt with
  `encodeDevReceipt({ product_id, transaction_id })`.

`createReceiptVerifier(config)` picks the adapter (default dev off-prod, Apple
when `IAP_VERIFIER=apple` or in production).

## Idempotent granting

`service.ts::validateAndGrant` → `decideIapOutcome` (PURE, in `grant.ts`):
- `granted` — upsert `purchase_transactions` (status `verified`), then credit via
  `store.ts` (tokens → one `token_transactions` row keyed `purchase:<txn>`;
  entitlement → one `purchase_entitlements` row). Both are idempotent.
- `duplicate` — transaction already `verified`: no re-grant (`UNIQUE(transaction_id)`).
- `invalid` — verification failed.
- `refunded` / `revoked` — reverse the grant (deactivate entitlement or post a
  negative `refund`/`revocation` ledger row).

Pure logic (`grant.ts`, `verifier.ts` parsing) is unit-tested; the DB layer
(`store.ts`) is a `PurchaseStore` interface with a service-role Supabase
implementation.

## Configuration (env — see rootLevelNeed to add to `.env.example`)

Read via `config.ts` (not the shared `env.ts`).

| Var | Default | Meaning |
|---|---|---|
| `IAP_VERIFIER` | `dev` (off-prod) / `apple` (prod) | Which adapter to use |
| `APPLE_IAP_BUNDLE_ID` | — | App bundle id (verification assertion) |
| `APPLE_IAP_ISSUER_ID` | — | App Store Server API issuer id |
| `APPLE_IAP_KEY_ID` | — | App Store Server API key id |
| `APPLE_IAP_PRIVATE_KEY` | — | App Store Server API private key (PEM) |
| `APPLE_IAP_ENVIRONMENT` | `sandbox` | `sandbox` or `production` |

The dev adapter refuses to run in production; production requires the Apple vars.
