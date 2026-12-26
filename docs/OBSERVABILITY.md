# Observability seam (API)

SPEC §20 (performance) · §21 phase-7 (monitoring). A thin, additive,
vendor-neutral set of hooks in `services/api/src/observability/`, plus the
`health` API module. It adds signals without rewriting any feature module or the
bootstrap. Ops config that consumes these lives in `infrastructure/monitoring/`.

## Endpoints (`health` module, mounted at `/health`)

| Route | Purpose | DB? |
|---|---|---|
| `GET /health` | Legacy bare probe (served by the bootstrap). | no |
| `GET /health/live` | Liveness — process + event loop up. Restart target on sustained failure. | no |
| `GET /health/ready` | Readiness — hard deps (Postgres) reachable. 200 ready / **503** not. | yes |
| `GET /health/metrics` | In-process metrics snapshot. JSON, or `?format=prometheus`. Guard with `METRICS_TOKEN`. | no |

Verified locally: `/health/live` → 200; `/health/ready` → **503** with
`{"name":"database","ok":false,"detail":"fetch failed"}` when no DB gateway is
up (honest readiness — no synthetic green).

## Seam APIs

```ts
import { metrics, initMetrics, createInMemoryMetricsSink, createNoopMetricsSink } from "./observability/metrics.js";
import { errorReporter, initErrorReporter, createErrorReporterFromEnv } from "./observability/errors.js";
import { metricsMiddleware } from "./observability/middleware.js";
import { runReadinessChecks, databaseReadinessCheck } from "./observability/readiness.js";

metrics().increment("name", 1, { label: "v" });   // counter
metrics().observe("latency_ms", durationMs, {...}); // histogram
metrics().gauge("queue_depth", 42);                 // gauge
```

- **Metrics sink** — default is an in-process `InMemoryMetricsSink` (the labelled
  dev collector; bounded sample window, resets on restart). Production:
  `initMetrics(<forwarding sink>)` at boot (statsd / OTel / Prometheus push).
- **Error reporter** — default no-op; `createErrorReporterFromEnv(logger)` gives
  the console adapter in dev. A `ERROR_REPORTING_DSN` with no compiled transport
  logs one warning and falls back (never pretends to deliver remotely).
- **Readiness** — injectable checks; `databaseReadinessCheck()` runs a cheap
  head query. Any critical check failing → not ready.

## Config (env)

| Var | Default | Meaning |
|---|---|---|
| `METRICS_TOKEN` | unset (open in dev) | Bearer token required for `GET /health/metrics`. Set in prod + restrict by network ACL. |
| `ERROR_REPORTING_ENABLED` | `true` | `false` → no-op error reporter. |
| `ERROR_REPORTING_DSN` | unset | External tracker DSN. With no compiled transport, warns + console fallback. |

## rootLevelNeed — wire the request middleware + reporter (integration lead)

The per-request metrics + error capture middleware is **not** auto-wired, because
`services/api/src/index.ts` (the bootstrap) is owned by the integration lead and
this seam does not edit it. To enable it, add to `createApp()`:

```ts
import { metricsMiddleware } from "./observability/middleware.js";
import { initErrorReporter, createErrorReporterFromEnv } from "./observability/errors.js";
// after initLogger(...):
initErrorReporter(createErrorReporterFromEnv(log));
// as an early middleware:
app.use("*", metricsMiddleware());
```

Until wired, `/health/metrics` returns an empty snapshot (verified) — the seam,
sinks, readiness and the `health` endpoints are fully functional and unit-tested
regardless. Also recommended: add `METRICS_TOKEN` / `ERROR_REPORTING_*` to
`infrastructure/env/env.{production,staging}.example` (left to the env-template
owner to keep folder discipline).

## Follow-up emitters (for the product alert rules)
The commented rules in `infrastructure/monitoring/alerts.rules.example.yml`
need the owning modules to emit: `rate_limited_total{surface}`,
`score_submissions_flagged_total` / `_total` (SPEC §16), processing queue
depth/age + failed-job rate (SPEC §18), IAP verification failures (SPEC §10),
R2 request error rate (SPEC §20). Each is a one-liner through `metrics()` in the
owning module.

## Tests
`services/api/src/observability/*.test.ts` + `src/modules/health/routes.test.ts`
— 25 tests (metrics accumulation/quantiles/Prometheus, readiness aggregation +
timeout/throw, middleware record + 5xx capture, error-reporter honesty, health
live/ready/metrics incl. token guard). Run: `npx vitest run src/observability src/modules/health --root services/api`.
