# Local Development — song.money Rhythm (Phase 1)

How to stand up the whole Phase-1 backend locally **without any cloud account or
production credential** (SPEC §24), run the API and the chart-worker, and run
the integration + end-to-end tests. Everything here is owned by the devx layer:
`infrastructure/`, `scripts/`, `tests/`.

> Authoritative product spec: [`SPEC.md`](./SPEC.md). Architecture:
> [`ARCHITECTURE.md`](./ARCHITECTURE.md). DB: [`DATA_MODEL.md`](./DATA_MODEL.md).
> Chart format: [`CHART_FORMAT.md`](./CHART_FORMAT.md).

## TL;DR

```bash
# 1. configure (dev-only values; not secrets)
cp infrastructure/env.local.example infrastructure/.env.local

# 2. bring the environment up (idempotent): DB + storage + schema + seed
scripts/dev-up.sh                 # auto-detects Docker; falls back to local PG
#   scripts/dev-up.sh --no-docker  # force the Homebrew-Postgres + local-fs path

# 3. verify the DB-level invariants (SPEC §19/§23)
scripts/verify-db.sh

# 4. run the services (two terminals)
scripts/run-api.sh                # http://localhost:8787/health
scripts/run-worker.sh             # Python chart-worker

# 5. run the tests (integration + end-to-end)
scripts/e2e.sh
```

## Toolchain

Required: **node ≥ 20**, **python ≥ 3.12**, **ffmpeg** (8.x verified), and a
Postgres client+server — either **Docker** (for `docker-compose.yml`) or a local
**Postgres 14+** with `psql` on `PATH`. `godot 4.7.2` is only needed in Phase 2.

Check:

```bash
node --version && python3 --version && ffmpeg -version | head -1 && psql --version
```

## The two local backends

Selected by `infrastructure/.env.local`:

| | Docker stack (preferred) | No-Docker fallback |
|---|---|---|
| Postgres | `postgres` container (`docker-compose.yml`) | local Homebrew Postgres |
| Object store (R2) | **MinIO** S3 (`R2_MODE=minio`) | **filesystem adapter** (`R2_MODE=local-fs`) |
| Start | `docker compose -f infrastructure/docker-compose.yml up -d` | `brew services start postgresql@16` |

`scripts/setup.sh` auto-detects a running Docker daemon and uses the stack;
otherwise it uses local Postgres + the filesystem R2 adapter. Force the fallback
with `--no-docker`.

Both are **dev adapters** for external infrastructure, never for product
behaviour: audio transcoding and chart generation are *always* the real worker
(SPEC §24). The filesystem adapter logs `adapter=local-fs` on every use; the
Supabase `auth` stand-in (`infrastructure/supabase/00_dev_auth_shim.sql`) is a
clearly-labelled shim and is never applied to a real Supabase project.

## Required environment variables

The full catalogue is the repo-root `.env.example`. For local dev, copy
`infrastructure/env.local.example` → `infrastructure/.env.local` and keep the
defaults. The scripts load env in this order (later wins only for unset keys):
`infrastructure/env.local.example` → `infrastructure/.env.local` → repo `.env` →
your shell environment.

Key variables:

| Variable | Purpose | Local default |
|---|---|---|
| `DATABASE_URL` | dev database (API + worker + queue) | `postgresql://localhost:5432/songmoney_rhythm_dev` |
| `MAINTENANCE_DATABASE_URL` | used only to create/drop dev & test DBs | `postgresql://localhost:5432/postgres` |
| `TEST_DATABASE_URL` | ephemeral DB the tests create and drop | `postgresql://localhost:5432/songmoney_rhythm_test` |
| `R2_MODE` | `minio` or `local-fs` | `local-fs` |
| `R2_ENDPOINT` / `R2_ACCESS_KEY_ID` / `R2_SECRET_ACCESS_KEY` / `R2_BUCKET` | S3 settings (MinIO) | MinIO dev values |
| `R2_LOCAL_DIR` | filesystem adapter root | `.localdev/r2` |
| `FFMPEG_PATH` | ffmpeg binary | `ffmpeg` |
| `API_PORT` / `API_HOST` | API bind | `8787` / `127.0.0.1` |
| `JOB_WORKER_*` | worker poll/lease/retry tuning | see template |

Supabase keys (`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`)
are placeholders locally; the API still requires them to boot. With
`supabase start` (Docker) use the values `supabase status` prints. **No
Spotify/SoundCloud credentials are ever required (SPEC §13).**

## Scripts (`scripts/`)

All are idempotent and safe to re-run.

| Script | What it does |
|---|---|
| `dev-up.sh [--no-docker]` | `setup.sh` + `seed.sh`, then prints next steps. |
| `setup.sh [--no-docker]` | Start services (if Docker), ensure R2 backend, create the dev DB, apply the dev auth shim + migrations `0001..0003`. |
| `migrate.sh [URL]` | (Re)apply the shim + migrations to the dev DB (or a given URL). |
| `verify-db.sh [URL]` | Run `0004_verify.sql` — asserts the DB-level invariants (SPEC §19/§23). |
| `seed.sh` | Seed a dev artist + player (fixed UUIDs, idempotent). |
| `run-api.sh [--build]` | Run the Hono API (tsx watch, or built `node dist`). |
| `run-worker.sh [--once]` | Run the Python chart-worker (creates its venv on first run). |
| `e2e.sh [pytest args]` | Create the test venv, run the integration + E2E suite. |
| `teardown.sh [--purge]` | Drop the dev + test DBs; stop Docker; `--purge` also removes local-fs data + venvs. |

### Database scheme (local)

A plain Postgres has no Supabase `auth` schema or `anon`/`authenticated`/
`service_role` roles, so the real migrations cannot apply as-is. `setup.sh`/
`migrate.sh` first apply `infrastructure/supabase/00_dev_auth_shim.sql`, which
creates a minimal stand-in for those objects **for local dev only**. On Supabase
(dev-shared/staging/prod) the shim is not used — Supabase provides them.

If you prefer the Supabase CLI local stack (needs Docker): `supabase start`,
then point `DATABASE_URL` at the printed DB URL and run
`supabase db reset` (which applies `supabase/migrations/*`). The shim is not
needed in that case.

## Running the services

```bash
scripts/run-api.sh      # first run installs npm workspaces; serves /health
curl -s localhost:8787/health      # {"status":"ok",...}

scripts/run-worker.sh   # first run builds services/chart-worker/.venv (librosa, etc.)
```

The API mounts each `services/api/src/modules/<name>/` folder automatically
(SPEC §17). The worker claims jobs from the `processing_jobs` table with
`FOR UPDATE SKIP LOCKED` and advances the 15-state pipeline (SPEC §18).

## Tests (`tests/`)

```bash
scripts/e2e.sh                 # whole suite
scripts/e2e.sh -k determinism  # pass-through pytest args
# or directly, reusing your env:
python3 -m pytest tests -v
```

What runs:

| Test | Needs | Covers (SPEC §23) |
|---|---|---|
| `test_fixture_synthesis.py` | ffmpeg | original audio fixture is valid + **byte-deterministic** |
| `test_chart_contract.py` | — | chart **validity** rules + **deterministic content hash**; cross-checks the worker's pydantic mirror |
| `test_db_migrations.py` | Postgres | case-insensitive username uniqueness; non-negative balance; token idempotency + append-only; duplicate-purchase prevention; durable unlocks; exactly-one-current-chart; runs `0004_verify.sql` |
| `e2e/test_e2e_pipeline.py` | Postgres + ffmpeg + **the real worker** | **the Phase-1 acceptance criterion** (below) |

The tests build and drop their own isolated `TEST_DATABASE_URL` database and
write storage into a pytest temp dir, so they never touch your dev DB or repo.

### The Phase-1 acceptance criterion (`e2e/test_e2e_pipeline.py`)

> *"an uploaded master can be processed into three valid, versioned charts and
> stored assets."* (SPEC §21.1)

The E2E test synthesizes an original master with ffmpeg, stages the pipeline
input (artist + song + immutable rights attestation, master uploaded to the R2
adapter, a processing job enqueued), **runs the real chart-worker**, and asserts:

- the song reaches `published`;
- exactly three current charts exist (easy/medium/hard), each **valid** per
  `CHART_FORMAT.md`;
- each chart is **versioned** (`chart_version ≥ 1` + a `chart_versions` archive
  row);
- charts are **deterministic** — the same audio yields the same per-difficulty
  content hash;
- derived assets (transcoded audio, preview, chart) are **stored**.

**Status in the Phase-1 foundation:** the chart-worker run loop + per-state
pipeline bodies are owned by the audio-processing agent and currently ship as
`NotImplementedError` (the CLI prints *"run loop not implemented"*). Until they
land, the E2E test **stages the input for real and then SKIPs with a precise
reason** — it never fakes a pass or substitutes a mock chart generator (SPEC
§24). When the worker is implemented, the same test runs the full assertion with
no changes. You will see:

```
SKIPPED e2e/test_e2e_pipeline.py ... E2E acceptance pending the real pipeline.
  worker: chart-worker run loop is the Phase-1 foundation stub ...
```

## Troubleshooting

- **`psql: could not connect`** — start Postgres (`brew services start
  postgresql@16`) or the Docker stack; confirm `MAINTENANCE_DATABASE_URL`.
- **Docker hangs / daemon down** — use `scripts/setup.sh --no-docker` with
  `R2_MODE=local-fs`.
- **`relation "auth.users" does not exist`** — the dev auth shim was not applied;
  re-run `scripts/migrate.sh` (it applies the shim first).
- **Worker venv install is slow** — `librosa`/`numpy` are large; first run only.
- **E2E skips** — expected until the chart-worker pipeline is implemented (see
  above). The other suites still run and must pass.
- **MinIO bucket missing** — the `minio-setup` compose job creates it; re-run
  `docker compose -f infrastructure/docker-compose.yml up -d`.

## Teardown

```bash
scripts/teardown.sh            # drop dev+test DBs, stop Docker
scripts/teardown.sh --purge    # also delete local-fs storage + venvs
```
