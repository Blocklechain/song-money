# Assumptions & Decisions — Phase 1 Foundation

Technical decisions made by the architecture/integration lead while laying the
shared foundation (SPEC §27 authorizes making reasonable decisions
independently and documenting them). Later agents build on these.

## Tooling & versions

- **Node ≥ 20.11** (verified v20.19 on the build machine). **npm workspaces**
  for the monorepo (no pnpm/turbo — fewer moving parts, SPEC §20 economy).
- **TypeScript 5.7.2, strict**, plus `noUncheckedIndexedAccess`,
  `verbatimModuleSyntax`, `isolatedModules`, `moduleResolution: Bundler`. ESM
  everywhere (`"type": "module"`).
- **zod 3.24** is the only runtime dependency of `packages/contracts`.
- **Hono 4.6** + `@hono/node-server` for the API (SPEC §17 names Hono). Node
  runtime (not Bun/Deno) for the widest tooling support; `tsx` for dev.
- **Python 3.12** (verified 3.12.9) for the chart-worker; **pydantic 2** mirrors
  the contracts; **psycopg 3** for Postgres; **boto3** for R2 (S3-compatible).
  ffmpeg is a system binary configured via `FFMPEG_PATH`, not a pip package.
- **Godot 4.7.2** for the game (SPEC §17 decision), Phase 2+.

## Contracts (source of truth)

- `packages/contracts` is the single source of truth. The Godot client and the
  Python worker consume **mirrors** (JSON schema / GDScript constants;
  `chart_worker/schema.py`) rather than importing TS, per SPEC §17. A
  cross-language fixture test (chart-generation agent) guards the mirror.
- Field naming is **snake_case** across all DTOs and the chart format, matching
  Postgres columns and keeping one casing convention across TS/Python/GDScript.
- Enums are centralized in contracts: `Difficulty`, `NoteKind`,
  `ProcessingState` (15 + `failed`), `JobFailureReason`, `TokenKind`,
  `TokenSource`, `TokenReason`, `VisualizerMode` (10), `VisualizerIntensity`,
  `ExternalLinkProvider`, `ExternalLinkKind`, plus DTO-local enums
  (`SongStatus`, report/takedown/moderation statuses).
- The chart schema enforces cross-field validity rules (sorted notes, no
  overlaps, in-duration, note_count match) via `superRefine`, mirrored in the
  pydantic model. Generation-time quality rules (density, lane runs) are the
  worker's quality-validation step, not schema checks.

## API

- **Module-per-folder with a filesystem auto-loader** (`src/router.ts`): each
  backend agent owns one `src/modules/<name>/` folder exporting a Hono router;
  no central registry to merge-conflict on (SPEC §22 parallelism).
- The API runs with the **service-role** Supabase key and asserts ownership in
  code; RLS is the backstop for anon/auth-key access from the public websites.
- Auth tokens are Supabase-issued JWTs validated via `auth.getUser(token)`.
  Passkeys (SPEC §14) use Supabase's supported approach — no custom crypto.
- Uniform error envelope `ApiErrorResponse`; errors are `AppError` with a
  machine code + HTTP status.

## Job queue

- **Postgres `processing_jobs` + `FOR UPDATE SKIP LOCKED`** (SPEC §18, §20); no
  broker. Lease via `locked_by`/`locked_at`; stalled-lease recovery via a
  visibility timeout. History is a separate append-only
  `processing_job_history` table; the API composes the `history` DTO array.
- Bulk/super-upload uses the **same pipeline**, rows grouped by `batch_id`
  (table `upload_batches`); overall progress is an aggregate query.
- **Token protection:** an upload token is consumed only on reaching
  `published`, never on `failed` (SPEC §10) — enforced where `publish` runs,
  documented in `jobs.py`.

## Storage

- Clients upload masters/artwork via **presigned R2 PUT** URLs (the API never
  proxies large bodies). Size/type limits are **env-driven** (`.env.example`),
  not hardcoded. Content-hash dedupe is supported (SPEC §20).
- Masters are private; derived assets (transcoded audio, previews, charts) are
  served via signed/CDN URLs. Large charts may be stored as an R2 asset instead
  of inline `jsonb` (`song_charts.notes`), decided by the backend agent by size.

## Data model additions beyond SPEC §19

SPEC §19 says "at least" these tables. The foundation adds two auxiliary tables
the queue/bulk design needs: `processing_job_history` (audit) and
`upload_batches` (super-upload grouping). All §19 tables are specified in
`DATA_MODEL.md`.

## Scope boundaries for Phase 1

- Scoring windows/weights are **finalized in Phase 2** (`SCORING.md` stub); only
  the fixed invariants (`max_score`, judgments, grades, server authority) are
  committed now.
- `packages/ui`, `apps/*` are **placeholders** (READMEs only) for later phases.
- The API modules, SQL migrations, worker pipeline bodies, and Godot client are
  implemented by their respective build agents on top of this foundation. The
  foundation deliberately leaves method bodies as `NotImplementedError` /
  empty module folders rather than fake implementations (SPEC §22, §24: no
  placeholders masquerading as complete features).

## Workspaces note

`apps/game`, `apps/artist-portal`, `apps/leaderboards` are declared npm
workspaces but currently hold only READMEs; their `package.json` arrives with
each app's phase. Root `build`/`typecheck`/`test` use `--if-present` so missing
scripts are skipped cleanly.

## Verification done

- `npm run typecheck` — clean across `contracts`, `shared`, `api`.
- `npm run build` — all three TS packages emit.
- `npm run test` (contracts) — 9/9 pass (chart validity + state ordering).
- `python -m py_compile` — all `chart_worker` modules compile.
