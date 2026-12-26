# Load-test results — song.money Rhythm API

SPEC §20 (performance) / §21 phase-7 (load testing). This records what was
actually run, with real numbers, and what is **not-yet-run** and why — no
fabricated passes (SPEC §22/§24).

## Environment of record

| | |
|---|---|
| Date | 2026-12-26 |
| Host | macOS (darwin 25.5.0), Node v20.19.4 |
| API | `services/api` booted locally via `tsx src/index.ts` on `127.0.0.1:8787` |
| Harness | `loadtest.mjs` (zero-dependency Node driver; k6 not installed on this host) |
| DB | **NOT running** — no local Supabase gateway (Docker was not up; no `supabase start`) |

## Run 1 — smoke (`/health/live`), REAL numbers ✅

Command:

```
BASE_URL=http://localhost:8787 PROFILE=smoke VUS=50 DURATION_S=10 WARMUP_S=2 \
  node infrastructure/load-test/loadtest.mjs
```

Result (recorded 10s window, 50 concurrent VUs):

| Metric | Value |
|---|---|
| Total requests | 202,771 |
| Throughput | **20,275 req/s** |
| Errors | 0 (error_rate 0.0000) |
| Latency p50 | 2.12 ms |
| Latency p95 | 3.68 ms |
| Latency p99 | 5.18 ms |
| Latency max | 97.41 ms |

This exercises the liveness probe + the full Hono routing/error stack with no
DB dependency. It establishes a per-instance ceiling for the request pipeline
itself (~20k rps single Node process, sub-6ms p99) and proves the harness,
warmup, quantile math, and JSON report are correct end-to-end.

## Run 2 — reads (`/catalog`, `/leaderboards`), honest DB-down capture ✅

Command: `BASE_URL=http://localhost:8787 PROFILE=reads VUS=20 DURATION_S=5 node loadtest.mjs`

| Scenario | Requests | Statuses |
|---|---|---|
| `health_live` | 3,361 | 200 |
| `catalog_browse` | 16,289 | **500** |
| `leaderboard_global` | 6,612 | **500** |

Error rate 0.872. The data endpoints return **500** because there is no Supabase
gateway behind them on this host. This is reported as-is: the harness captures
reality and does **not** paper over a down dependency with a synthetic green.
It confirms the read scenarios are wired to the correct paths/queries and will
produce meaningful latency once a DB-backed stack is targeted.

## NOT-YET-RUN — full hot-path run (catalog/leaderboards/submit_score/unlock) ⚠️ GATED

A meaningful run of the data + write hot paths needs a DB-backed API, which is a
**gated** step (owner/integration-lead):

- **Option A (local full stack):** Docker Desktop running → `supabase init` +
  `supabase start` (PostgREST + GoTrue at `:54321`), point the API's
  `SUPABASE_URL`/keys at what `supabase status` prints, apply migrations, then
  seed a published song + chart and mint a user JWT.
- **Option B (staging):** target the staging deployment
  (`infrastructure/env/env.staging.example`) with a staging JWT + seeded song.
  **Never** target a live production user-facing stack without the owner's go.

Then:

```
# k6 (preferred, once installed: brew install k6)
PROFILE=hot BASE_URL=<staging> AUTH_TOKEN=<jwt> SONG_ID=<uuid> \
  ./infrastructure/load-test/run-load.sh

# or the Node fallback
PROFILE=hot BASE_URL=<staging> AUTH_TOKEN=<jwt> SONG_ID=<uuid> \
  DURATION_S=60 VUS=50 node infrastructure/load-test/loadtest.mjs
```

### What the hot run must confirm (SPEC §16 anti-abuse + §20)
- Catalog + leaderboard reads stay within SLO (`catalog_ms p95<400`,
  `leaderboard_ms p95<500`) under the target concurrency, with pagination
  holding (no unbounded scans).
- `submit_score` p95 < 800 ms for a non-flagged result.
- The ranked rate limiters **fire** under a flood: session-open returns 429 and
  excess submissions are recorded-but-flagged (rank stays null) — the limiter is
  the durable Postgres fixed window, so caps must hold across API instances.
- `http_req_failed` rate < 5%; no silent-zero credits or half-recorded bests.

Record the headline numbers + pass/fail here and in
`docs/appstore/RELEASE_CHECKLIST.md` §5 once the gated run is executed.
