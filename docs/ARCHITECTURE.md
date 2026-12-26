# Architecture — song.money Rhythm

System overview and the structural decisions every other agent builds on.
Authoritative product requirements live in [`SPEC.md`](./SPEC.md); this document
records *how* the Phase-1 foundation realizes them.

## 1. System overview

```
                         ┌──────────────────────────┐
        Godot 4.7 game   │   apps/game (Phase 2+)    │
        (iOS-first)      └─────────────┬────────────┘
                                       │ REST (JSON, zod-shaped DTOs)
  Next.js artist portal ───────────────┤
  Next.js leaderboards  ───────────────┤
                                       ▼
                          ┌──────────────────────────┐
                          │   services/api (Hono)     │  module-per-folder
                          │   service-role Supabase   │  auth, uploads, songs,
                          └───────┬───────────┬───────┘  processing, moderation
                                  │           │
                 presigned PUT    │           │ enqueue job row
                                  ▼           ▼
                   ┌────────────────┐   ┌──────────────────────────┐
                   │ Cloudflare R2  │   │ Supabase Postgres         │
                   │ masters(priv), │   │ tables + RLS + Auth       │
                   │ audio, art,    │   │ processing_jobs (queue)   │
                   │ previews,charts│   └─────────────┬────────────┘
                   └────────▲───────┘                 │ FOR UPDATE SKIP LOCKED
                            │                          ▼
                            │            ┌──────────────────────────┐
                            └────────────┤ services/chart-worker (Py)│
                      read master,       │ ffmpeg + librosa +        │
                      write derived      │ deterministic charting +  │
                      assets             │ job state machine         │
                                         └──────────────────────────┘
```

- The **API** is the only writer of financial/entitlement state and the only
  issuer of R2 presigned URLs. It runs with the Supabase **service-role** key
  and therefore asserts ownership in code (it bypasses RLS).
- The **chart-worker** is a separate Python process. It claims rows from the
  `processing_jobs` table, reads the master from R2, writes transcoded audio /
  preview / artwork-derived / chart assets back to R2, and advances the job
  state machine. HTTP requests never block on analysis (SPEC §18).
- The **Godot client** never depends on TS at runtime. It consumes a *mirror*
  of `packages/contracts` (generated JSON schema / GDScript constants) so the
  chart format and enums stay in lockstep without pulling Node into the game
  build (SPEC §17).

### Client/server boundary & RLS posture (SPEC §19)

This is an **API-only** architecture: **no client ever talks to PostgREST**.
Both the Godot game (`apps/game/scripts/net/*` → `SONGMONEY_API_BASE_URL`) and
the two Next apps (`apps/artist-portal`, `apps/leaderboards` → `config.apiBaseUrl`)
make plain HTTP calls to the song.money **API** and nothing else — none of them
depends on `@supabase/supabase-js`, and the `SUPABASE_ANON_KEY` never ships in a
client bundle (it is referenced only in server/infra env templates). The API
holds the keys: the **service-role** key for all data access (bypasses RLS,
asserts ownership in code) and the anon key only for Supabase **Auth** bearer
verification.

Consequence for RLS: the owner policies in `0002_rls.sql` (e.g. `songs_owner`,
`campaigns_owner`, which are column-unrestricted `for all to authenticated`) are
a **defence-in-depth backstop**, not the primary authorization gate. The oft-cited
risk — "if the anon key reached a browser, an owning artist could
`update songs set status='published'` via PostgREST, bypassing the processing
pipeline + moderation" — is **not reachable in this architecture** because the
anon key is never exposed to a client. If that ever changes (a client is given
direct PostgREST access), the owner policies MUST be tightened in a new migration
so privileged columns (`status`, moderation flags) cannot be set by the owner
role. As of Phase 7 this is left as-is, documented, by deliberate decision.

## 2. Monorepo map

npm workspaces (`package.json` → `workspaces`). TypeScript strict throughout
(`tsconfig.base.json`).

| Path | Language | Role | Phase |
|---|---|---|---|
| `packages/contracts` | TS (zod) | **Source of truth** for all shapes: chart format, enums, domain models, endpoint DTOs | 1 |
| `packages/shared` | TS | Dependency-free utils: env loader, logger, result/error, ids | 1 |
| `packages/ui` | TS/React | Shared web component library (placeholder) | 5+ |
| `services/api` | TS (Hono) | REST API, module-per-folder | 1 |
| `services/chart-worker` | Python 3.12 | Audio analysis + chart generation + job pipeline | 1 |
| `apps/game` | Godot 4.7 | Mobile rhythm game (placeholder) | 2+ |
| `apps/artist-portal` | Next.js | Artist upload + campaigns + analytics (scaffold; see §7) | 6 |
| `apps/leaderboards` | Next.js | Public read-only leaderboards (placeholder) | 4 |
| `supabase/migrations` | SQL | Versioned schema + RLS + seed | 1 (schema agent) |
| `infrastructure` | — | Local dev + ops | 1 |
| `docs` | md | SPEC + these docs | 1 |
| `tests` | — | Cross-cutting / integration tests | all |

### Package boundaries

- `@songmoney/contracts` depends only on `zod`.
- `@songmoney/shared` depends on nothing (Node built-ins only). **No business
  logic** lives here.
- `services/api` depends on both packages, `hono`, `@supabase/supabase-js`.
- `services/chart-worker` mirrors `contracts` in `chart_worker/schema.py`
  (pydantic) rather than importing TS.

TS packages publish `types` → `src/index.ts` so downstream typecheck resolves
sources directly; `build` emits `dist/` for runtime.

## 3. API module contract

The API bootstrap (`services/api/src/index.ts`) wires CORS, a uniform error
envelope, `/health`, and a **folder-based auto-loader** (`src/router.ts`). Every
`src/modules/<name>/routes.ts` that default-exports a Hono router is mounted at
`/<name>`. There is no central route registry.

This lets backend agents work in parallel without merge conflicts: each owns one
module folder. The contract is specified in
[`services/api/src/modules/README.md`](../services/api/src/modules/README.md).
Shared middleware (`requireAuth`, `optionalAuth`, `getAuth`), the validation
helper (`validate`/`validateBody`/`validateQuery`), the DB client (`db()`), and
the logger are provided by the foundation; modules import them.

All request/response bodies use `@songmoney/contracts` schemas. Agents must not
invent conflicting schemas (SPEC §22).

## 4. Job queue decision — Postgres table, no extra infra

Per SPEC §18 and §20 (minimize infrastructure), the processing queue is a
Postgres table `processing_jobs` claimed with `FOR UPDATE SKIP LOCKED` inside a
`WITH ... UPDATE ... RETURNING` statement (the exact SQL lives in
`services/chart-worker/chart_worker/jobs.py`). Properties:

- **Atomic claim, no double-processing:** `SKIP LOCKED` lets N workers claim
  disjoint rows without a broker.
- **Crash recovery:** each claim stamps `locked_by`/`locked_at`; a lease older
  than `JOB_WORKER_VISIBILITY_TIMEOUT_SECONDS` is reclaimable (recover-stalled).
- **Retry + token protection:** failures set `failure_reason`, `retry_eligible`,
  and increment `attempts` up to `max_attempts`. An upload token is consumed
  ONLY on reaching `published` (SPEC §10) — never on failure.
- **Auditability:** every transition appends to `processing_job_history`; the
  API composes the DTO `history` array from it.
- **Bulk = same pipeline:** super-upload enqueues many rows sharing a
  `batch_id`; overall progress is an aggregate query (SPEC §10, §18).

Rejected alternatives: a dedicated broker (Redis/SQS/RabbitMQ) — more infra and
cost for no Phase-1 benefit; cron polling without `SKIP LOCKED` — races under
concurrency.

## 5. Dev adapters policy (SPEC §24)

A working local path must exist without production credentials, and mock
functionality must never be silently substituted for production functionality.

- External dependencies (R2, ffmpeg, Apple IAP) are reached through **clearly
  labeled adapters**. When a required credential/binary is absent in
  development, the adapter logs `"adapter=dev"` and behaves in a documented,
  obviously-fake way (e.g. a local-filesystem stand-in for R2). It is never
  silent.
- Compliance / KYC-style hooks are out of scope for this product (no crypto, no
  payouts); Apple IAP verification is server-authoritative in Phase 3.
- Secrets live only in `.env` (git-ignored). `.env.example` enumerates every
  variable. No secret is committed (SPEC §25).

## 6. Error + logging conventions

- Errors cross boundaries as `AppError` (`@songmoney/shared`) carrying a
  machine code + HTTP status; the API renders the `ApiErrorResponse` envelope
  from `@songmoney/contracts`.
- Logs are line-delimited JSON (`createLogger`) with `svc`, `level`, `ts`,
  `msg`. Each service initializes one logger at boot.

## 7. Artist Portal scaffold (Phase 6)

`apps/artist-portal` is a Next.js 15 App-Router console (artists only: uploads,
campaigns, analytics — not gameplay). The **scaffold agent** owns the shared
skeleton; three **build agents** fill disjoint route folders:

| Route folder | Owner |
|---|---|
| `app/(auth)/`, `app/upload/`, `app/profile/` | auth/upload |
| `app/songs/`, `app/campaigns/` | campaigns |
| `app/analytics/` | analytics |

Shared seams the build agents consume (do not re-implement):

- **Session / auth** — `src/lib/session.tsx`: `SessionProvider`, `useSession()`
  (`signIn`/`signUp`/`establish`/`signOut`), `useApi()`. Reflects a server-issued
  session only; the server stays the sole authority (SPEC §16).
- **Typed API client** — `src/lib/api.ts`: `ApiClient.request({ schema })` parses
  every response through a `@songmoney/contracts` DTO. No hand-rolled fetch.
- **Route guard** — `src/components/AppChrome.tsx` gates everything except
  `PUBLIC_PATH_PREFIXES` (the one shared constant the auth agent extends for new
  public routes), redirecting to `/sign-in?next=…`.
- **UI primitives** — `src/components/ui/*` (`Button`, `Card`, `Field`,
  `DataTable`, toasts, loading bar) + design tokens in `app/globals.css`
  (light/dark via `data-theme`).

### Cross-folder seam / rootLevelNeed

The portal imports `@songmoney/contracts` from **client** components. The
contracts barrel re-exports `canonical.ts`, which `import`s `node:crypto`
(server-only chart hashing). That breaks the client webpack bundle on the
`node:` scheme, so the portal's `next.config.mjs` rewrites `node:*`→bare and
stubs `crypto` for the client build only (the crypto path is never reached on
the client). **Integration ask for the lead:** have `@songmoney/contracts`
lazy-import `node:crypto` inside its hashing functions (or expose a browser-safe
entry) so this client-side workaround can be deleted. Separately, the passkey
ceremony DTOs still live in `services/api/src/modules/auth/dto.ts`; promoting
them into `@songmoney/contracts` would let the auth build agent type the passkey
UI from contracts instead of locally.
