# Provisioning Runbook — song.money (production & staging)

Step-by-step runbook to stand up the **owner-provided** (SPEC §25) production
(and staging) infrastructure and wire the services to it: Supabase, Cloudflare
R2, the API + chart-worker, the two Next.js sites, DNS/TLS, the Apple app, IAP
products, signing, and the TestFlight upload.

> **Local dev needs NONE of this.** To run the whole backend with no cloud
> account or production credential, see [`../docs/LOCAL_DEV.md`](../docs/LOCAL_DEV.md)
> (`scripts/dev-up.sh` → Postgres + local-fs/MinIO R2 + schema + seed). The dev
> path uses clearly-labelled dev adapters only and is confirmed working without
> any production secret (SPEC §24/§27). This file is the **production** path.

## Legend
- **GATED** — requires the owner's real account/credentials. An agent cannot
  perform or fake it. Nothing below fakes a signed build, an upload, or a
  purchase (SPEC §22/§24/§27).
- **AUTOMATABLE** — a scripted/CLI step an operator runs once credentials exist.

## Conventions
- Env templates (placeholders only, no secrets): [`env/`](./env/).
  - `env/env.production.example` — API + chart-worker + sites (production).
  - `env/env.staging.example` — isolated staging mirror.
  - `env/env.apple.example` — Apple/StoreKit server verification + IAP ids.
  - Root [`../.env.example`](../.env.example) is the authoritative variable catalogue.
- Copy a template to the deploy target's **secret store** (host env vars or a
  `.env` that is never committed — `.gitignore` blocks `.env`, `.env.*`, `*.p8`,
  `*.mobileprovision`, `*.p12`, `secrets/`). Fill every `__FILL_ME__`.
- **Secrets never enter git.** `SUPABASE_SERVICE_ROLE_KEY`, `INTERNAL_API_KEY`,
  the R2 secret, and any Apple `.p8` are server-only; rotate anything pasted into
  a shell or CI log.

---

## 0. Prerequisites — GATED (owner accounts)

- [ ] **GATED:** Supabase account / organization.
- [ ] **GATED:** Cloudflare account with R2 enabled.
- [ ] **GATED:** Hosting provider(s) for: the Hono API, the Python chart-worker
      (a long-running process, not a request-scoped function), and the two
      Next.js apps (`apps/artist-portal`, `apps/leaderboards`).
- [ ] **GATED:** A registered domain with DNS control.
- [ ] **GATED:** Apple Developer Program membership (for the iOS/IAP path).
- [ ] **AUTOMATABLE:** Operator toolchain on the deploy/admin box — `psql`
      (PostgreSQL 14+ client), `node ≥ 20`, `python ≥ 3.12`, `ffmpeg`/`ffprobe`,
      and optionally the `supabase` CLI and the R2/S3 `aws` CLI.

> Do steps 1–6 for **staging first** (using `env/env.staging.example` and a
> separate Supabase project + R2 bucket), run the load test (§6), then repeat for
> production. Never point staging at production data.

---

## 1. Supabase project — GATED create, then AUTOMATABLE (SPEC §14, §19)

1. **GATED:** Create a Supabase project (a separate one per environment —
   staging and production must not share a database). Choose a region close to
   your users/hosting.
2. **GATED:** From **Project Settings → API**, capture into the env file:
   - `SUPABASE_URL` = `https://<ref>.supabase.co`
   - `SUPABASE_ANON_KEY` (public, RLS-gated — safe for clients)
   - `SUPABASE_SERVICE_ROLE_KEY` (**server-only**, bypasses RLS)
   - `DATABASE_URL` = `postgresql://postgres:<db-password>@db.<ref>.supabase.co:5432/postgres`
     (from **Project Settings → Database → Connection string**).
3. **AUTOMATABLE — apply the schema.** Apply the canonical migration set **in
   order**, directly against the production `DATABASE_URL`. Supabase already
   provides the `auth` schema and the `anon`/`authenticated`/`service_role`
   roles, so **do NOT apply the dev auth shim** and **do NOT run
   `scripts/migrate.sh`** here (that script is dev-only and applies the shim).
   The ordered set is `0001, 0002, 0003, 0005, 0006, 0007, 0008, 0009, 0010`
   (**`0004` is verify-only** — it is a test harness, not schema, and is run in
   step 5, not here). This list matches `scripts/_lib.sh::apply_schema` and
   `tests/conftest.py`; when a new migration lands, add it here too.

   ```bash
   # Run from the repo root with DATABASE_URL set to the PRODUCTION connection
   # string (export it; do not commit it).
   for m in 0001_init 0002_rls 0003_seed \
            0005_auth_moderation 0006_economy_rpcs 0007_leaderboards \
            0008_progression_challenges 0009_campaigns_analytics \
            0010_account_privacy; do
     echo ">>> applying $m"
     psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -f "supabase/migrations/${m}.sql"
   done
   ```

   (Alternatively, if you adopt the Supabase CLI: `supabase link --project-ref
   <ref>` then `supabase db push`. The repo currently drives migrations via the
   ordered `psql` loop above; the file set is identical.)
4. **GATED:** Configure **Auth** (SPEC §14): email/password with **email
   verification required** in production (`AUTH_REQUIRE_EMAIL_VERIFICATION=true`),
   and WebAuthn/passkey origins (`AUTH_WEBAUTHN_RP_ID`,
   `AUTH_WEBAUTHN_ORIGINS`) matching your deployed portal/leaderboard hosts.
5. **AUTOMATABLE — verify invariants.** Confirm RLS + DB-level guarantees hold
   against the real project (case-insensitive username uniqueness, non-negative
   balances, token idempotency + append-only ledger, duplicate-purchase
   prevention, durable unlocks). This runs `0004_verify.sql` read-only:

   ```bash
   DATABASE_URL="$PROD_DATABASE_URL" scripts/verify-db.sh
   # expect: "DB invariant checks passed"
   ```

Checklist:
- [ ] **GATED:** project created; keys + `DATABASE_URL` captured into the env file
- [ ] Migrations `0001,0002,0003,0005,0006,0007,0008,0009,0010` applied in order
- [ ] **GATED:** Auth providers + email verification + passkey origins configured
- [ ] RLS / invariants verified (`scripts/verify-db.sh` → "passed")

---

## 2. Cloudflare R2 — GATED create, then AUTOMATABLE (SPEC §17, §20)

1. **GATED:** Create a **private** bucket (per environment). Original masters are
   private user uploads and are **never** public (SPEC §15); only derived assets
   (transcoded audio, previews, artwork, charts) are served via the CDN base URL.
2. **GATED:** Create an R2 **API token / access key** scoped to the bucket.
   Capture into the env file: `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`,
   `R2_SECRET_ACCESS_KEY`, `R2_ENDPOINT`
   (`https://<account-id>.r2.cloudflarestorage.com`), `R2_BUCKET`, and
   `R2_PUBLIC_BASE_URL` (the CDN/public domain for derived assets only). Keep
   `R2_MODE=s3` (the production S3 adapter).
3. **AUTOMATABLE — CORS** for browser presigned uploads (artist portal). Allow
   the portal origin(s), methods `PUT, GET, HEAD`, the headers the uploader
   sends, and expose `ETag`. Example (apply with `aws s3api
   put-bucket-cors --endpoint-url "$R2_ENDPOINT" ...`):

   ```json
   [{ "AllowedOrigins": ["https://portal.<domain>"],
      "AllowedMethods": ["PUT","GET","HEAD"],
      "AllowedHeaders": ["content-type","content-md5","x-amz-*"],
      "ExposeHeaders": ["ETag"],
      "MaxAgeSeconds": 3600 }]
   ```
4. **AUTOMATABLE — lifecycle:** keep masters indefinitely; derived assets are
   regenerable from the master, so a lifecycle/versioning policy on them is
   optional. See [`backups/README.md`](./backups/README.md) for the master
   protection posture.

Checklist:
- [ ] **GATED:** private masters bucket created
- [ ] **GATED:** scoped access keys issued → `R2_*` (stored as secrets)
- [ ] CORS configured for the portal origin; lifecycle/versioning set

---

## 3. Deploy the services — GATED infra, AUTOMATABLE deploy (SPEC §17, §18)

1. **API (`services/api`, Hono).** Build and deploy behind `API_BASE_URL`.
   Inject the full `env/env.production.example` set as host secrets (never a
   committed file). Set `AUTH_BACKEND=supabase` (production MUST NOT use the
   in-memory dev auth adapter). Health check: `GET /health` → `{"status":"ok"}`.

   ```bash
   npm ci
   npm run build -w services/api
   # start under the host's process manager, e.g.:
   node services/api/dist/index.js        # binds API_HOST:API_PORT
   curl -fsS "$API_BASE_URL/health"       # expect {"status":"ok",...}
   ```
2. **Chart-worker (`services/chart-worker`, Python).** Deploy as a **persistent
   worker** (not a cron/function) with `ffmpeg` + `ffprobe` on `PATH`. It claims
   `processing_jobs` with `FOR UPDATE SKIP LOCKED` and advances the 15-state
   pipeline (SPEC §18); give it the same `DATABASE_URL`, `R2_*`, and `JOB_WORKER_*`
   env. Run at least one worker; scale horizontally if queue depth/age grows.
3. **Secrets** come only from the host secret store / env injection — never from
   a file in git. Confirm `ffmpeg -version` and `ffprobe -version` resolve on the
   worker host.

Checklist:
- [ ] API deployed; `/health` green behind `API_BASE_URL`; `AUTH_BACKEND=supabase`
- [ ] chart-worker running with `ffmpeg`+`ffprobe`; claiming jobs
- [ ] secrets injected from the template (nothing committed)

---

## 4. Deploy the websites — AUTOMATABLE (SPEC §2B/§2C)

Deploy `apps/artist-portal` and `apps/leaderboards` (Next.js). Point their
public env at the API (`API_BASE_URL`) and set `ARTIST_PORTAL_URL` /
`LEADERBOARDS_URL`. The leaderboards site must be **SSR/SEO-friendly** (public
ranking pages).

```bash
npm ci
npm run build -w apps/artist-portal
npm run build -w apps/leaderboards
# deploy each per your host (custom domain per step 5)
```

Checklist:
- [ ] artist-portal deployed + custom domain
- [ ] leaderboards deployed (server-rendered public pages) + custom domain

---

## 5. DNS & TLS — GATED (owner domain)

- [ ] **GATED:** `api.<domain>` → API; `portal.<domain>` → artist-portal;
      `leaderboards.<domain>` → leaderboards; TLS certificates issued/valid.
- [ ] `API_CORS_ORIGINS` includes the portal + leaderboard origins exactly.
- [ ] `AUTH_WEBAUTHN_RP_ID` is the registrable domain and
      `AUTH_WEBAUTHN_ORIGINS` list the real https origins.
- [ ] `APPLE_NOTIFICATIONS_URL` resolves to `https://api.<domain>/iap/apple/notifications`.

---

## 6. Observability, backups, load test (SPEC §20, §21.7)

1. **Monitoring** — [`monitoring/README.md`](./monitoring/README.md). Wire health
   checks (API `/health`, worker liveness), site uptime checks, and the product
   SLO signals: processing-job queue depth/age, failed-job rate, score-submission
   reject/flag rate (SPEC §16), IAP verification failures (SPEC §10), R2 error
   rate. Alert routing destination is **GATED** (owner provides the channel).
   Provider tokens/DSNs come from the deploy env, never from the repo.
2. **Backups** — [`backups/README.md`](./backups/README.md). Enable Supabase
   backups / PITR (priority: the financial tables `token_transactions`,
   `purchase_transactions`, `purchase_entitlements`). R2 masters are irreplaceable
   — enable versioning / a cross-location copy. **A backup policy is not done
   until a restore has been tested** — record the drill result in the release
   checklist §5.
3. **Load test** — [`load-test/README.md`](./load-test/README.md). Run against
   **staging** (never production without the owner's explicit go — **GATED**):
   catalog/leaderboard reads, ranked submission + rate limits, upload→processing
   throughput, IAP verification, and abuse simulation (score flooding, duplicate
   submissions). Record pass/fail + headline numbers in the release checklist §5.

Checklist:
- [ ] monitoring live on real signals (no synthetic "all green")
- [ ] backups scheduled + **restore drill performed and recorded**
- [ ] load test run on staging; results recorded

---

## 7. Apple app, IAP, signing & TestFlight — GATED (owner Apple account)

Server-side verification env is in [`env/env.apple.example`](./env/env.apple.example);
the client export pipeline is [`../apps/game/ios/README.md`](../apps/game/ios/README.md).
Until Apple credentials exist, the API uses the clearly-labelled dev
`StoreProvider`/`ReceiptVerifier` seam and **never trusts a client purchase flag**
(SPEC §10/§24).

1. **GATED:** Create the App Store Connect app record; bundle id
   **`song.money.alienbeing`**.
2. **GATED:** Create the **three IAP products** and set their ids in
   `env/env.apple.example` (and App Store Connect):
   - `IAP_PRODUCT_UPLOAD_TOKEN_1` — $1.00 → 1 upload token (consumable)
   - `IAP_PRODUCT_UNLOCK_TOKENS_10` — $1.00 → 10 unlock tokens (consumable)
   - `IAP_PRODUCT_SUPER_UPLOAD` — $19.99 one-time Super-Upload (non-consumable)
3. **GATED:** App Store Server API key: `APPLE_ISSUER_ID`, `APPLE_KEY_ID`, and the
   `.p8` (mounted as a secret via `APPLE_PRIVATE_KEY_PATH` / `APPLE_PRIVATE_KEY`
   — never committed). Configure App Store Server Notifications V2 →
   `APPLE_NOTIFICATIONS_URL`. Set `APPLE_IAP_ENVIRONMENT` (`sandbox` for
   TestFlight/review, `production` for release).
4. **GATED:** Signing — Distribution certificate + provisioning profile for
   `song.money.alienbeing`; put the Team ID in `apps/game/export_presets.cfg` (copied
   from `.example`) and `apps/game/ios/ExportOptions.plist`.
5. **GATED:** Build → archive → export IPA → **TestFlight upload** per
   `apps/game/ios/README.md` (fastlane lanes error until credentials exist; they
   never fake an upload).

Checklist:
- [ ] **GATED:** App Store Connect app record (bundle id `song.money.alienbeing`)
- [ ] **GATED:** three IAP products created + ids set; server verification live
- [ ] **GATED:** signing identity + provisioning profile installed
- [ ] **GATED:** archive built, validated, uploaded to TestFlight

---

## Secret handling (SPEC §25) — recap
Never commit a filled `.env`, a service-role key, an R2 secret, or an Apple
`.p8`. Use the host secret store. `.gitignore` already blocks `.env`, `.env.*`,
`*.p8`, `*.mobileprovision`, `*.p12`, `secrets/`, `.localdev/`. Rotate any secret
ever exposed in a shell history or CI log.

## ⚠️ Spotify / SoundCloud — NO credentials, EVER (SPEC §13)
No step in this runbook provisions a Spotify or SoundCloud credential, and no env
template contains a `SPOTIFY_*` / `SOUNDCLOUD_*` variable. External music links
are **user-pasted public links + keyless oEmbed only** (`EXTERNAL_LINK_OEMBED`);
they must never require an API key, OAuth client, token, or developer account —
including in production. Adding such a credential is a spec violation.

## No cryptocurrency / blockchain (SPEC §10)
Monetization is **Apple IAP only**. There is deliberately no payment-processor,
wallet, or crypto credential anywhere in this infrastructure.

## When the release checklist is satisfied
Cross off [`../docs/appstore/RELEASE_CHECKLIST.md`](../docs/appstore/RELEASE_CHECKLIST.md)
— it is the single go-live gate that ties migrations, env, moderation/reporting/
account-deletion, legal docs, App Privacy, StoreKit, monitoring, backups, load
test, and the signed+uploaded build together.
