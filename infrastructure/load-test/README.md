# infrastructure/load-test/ — load & abuse testing

SPEC §20 (performance) · §21 phase-7 (load testing) · §16 (anti-abuse).
Owner: Phase-7 Ops / testing-release agent.

Two harnesses hit the same hot endpoints:

| File | Use |
|---|---|
| `hot_paths.js` | **k6** script — the preferred harness (`brew install k6`). Thresholds encode the SLOs. |
| `loadtest.mjs` | Zero-dependency **Node 20** driver (built-in `fetch`) — runs with no install when k6 is absent. Mirrors the k6 mix. |
| `run-load.sh` | Wrapper: uses k6 if present, else the Node driver; writes results under `results/`. |
| `RESULTS.md` | Recorded runs with real numbers + what is gated/not-yet-run. |

## Hot paths covered (SPEC §8, §16, §20)
- **Reads:** catalog browse/detail (`GET /catalog`), per-song & global
  leaderboards (`GET /leaderboards`) — paginated, public.
- **Writes (auth):** song unlock (`POST /unlocks`, idempotent) and the ranked
  score flow (`POST /sessions` → `POST /scores`) which exercises **both**
  anti-abuse rate limiters.
- **Liveness:** `GET /health/live` as a pipeline-ceiling baseline.

## Quick start

```bash
# 1. start the API (needs a DB-backed stack for the data paths — see below)
scripts/run-api.sh

# 2a. smoke (health only — no DB needed), proves the harness + pipeline ceiling
./infrastructure/load-test/run-load.sh

# 2b. public reads + health
PROFILE=reads ./infrastructure/load-test/run-load.sh

# 2c. full hot mix incl. writes (needs a real JWT + a seeded published song)
PROFILE=hot AUTH_TOKEN=<supabase-jwt> SONG_ID=<uuid> \
  ./infrastructure/load-test/run-load.sh
```

Env knobs: `BASE_URL` (default `http://localhost:8787`), `PROFILE`
(`smoke|reads|hot`), `VUS`, `DURATION_S`, `AUTH_TOKEN`, `SONG_ID`,
`DIFFICULTY`, `CHART_VERSION`.

## Running the DATA paths (gated prerequisite)
The read/write endpoints need a DB-backed API (Supabase PostgREST + GoTrue).
`scripts/run-api.sh` alone boots the process, but against a placeholder
`SUPABASE_URL` the data endpoints return 500 and `/health/ready` is 503 — by
design (honest readiness). To get real data-path numbers, bring up a backing
stack first (local `supabase start`, or a staging deployment). See
`RESULTS.md` → "NOT-YET-RUN" for the exact steps + what the run must confirm.

## What a full run must confirm (SPEC §16 + §20)
- Catalog/browse + leaderboard reads under load stay within SLO and keep
  pagination (no unbounded scans).
- Ranked score-submission path holds: non-flagged p95 < 800 ms; the Postgres
  fixed-window rate limiters fire under a flood (session-open 429; excess
  submissions recorded-but-flagged, rank null) **across API instances**.
- Duplicate-submission / trivial ranking-manipulation gates hold (SPEC §16, §8).
- Upload → processing throughput + IAP verification (SPEC §10, §18) — add
  scenarios here when those paths are load-targeted; today's harness covers the
  catalog/leaderboard/submit/unlock hot set.

## Hard rules
- Target **local** or **staging** (isolated Supabase + R2). **Never** a live
  production user-facing stack without the owner's explicit authorization
  (GATED). `run-load.sh` defaults to local.
- No credentials committed here — pass `AUTH_TOKEN` from the environment; pull
  the target from the staging env file.
- Result artifacts in `results/` are git-ignored (machine-generated). Record the
  headline pass/fail + numbers in `RESULTS.md` and
  `docs/appstore/RELEASE_CHECKLIST.md` §5.
- 429s from the rate limiter are an expected PASS signal under a flood, not an
  error — the harness counts only status 0 / 5xx as errors.
