# infrastructure/monitoring/ — observability

SPEC §21 phase-7 "monitoring" · §18/§20 signals. Owner: Phase-7 Ops agent.
Config here is vendor-neutral and secret-free; provider tokens/DSNs live in the
deploy env or host secret store.

| File | What |
|---|---|
| `healthchecks.json` | Synthetic/uptime probe definitions (API live/ready, portal, leaderboards). |
| `prometheus.scrape.example.yml` | Scrape config for the API metrics endpoint. |
| `alerts.rules.example.yml` | Alert rules (availability live today; product/SLO rules commented pending emitters). |
| `ABUSE_PREVENTION.md` | Anti-abuse review of the rate limiter + every abuse surface (SPEC §16). |

## The observability seam (in the API)

The API carries a thin, pluggable seam (`services/api/src/observability/`, see
`docs/OBSERVABILITY.md`):

- **Health endpoints** — `GET /health/live` (liveness, no DB), `GET /health/ready`
  (readiness: Postgres reachable → 200, else 503), `GET /health/metrics`
  (in-process snapshot, JSON or `?format=prometheus`). The bare `GET /health`
  stays as-is.
- **Metrics sink** — counters / gauges / latency histograms. Default is an
  in-process collector (the labelled dev adapter); production wires a forwarding
  sink via `initMetrics()`.
- **Error-reporting hook** — pluggable; console adapter in dev. A DSN with no
  transport warns loudly and falls back (never silently "delivers").

## What to monitor (signals)
- **Availability:** API `/health/ready`, portal + leaderboards uptime.
- **API health:** 5xx rate, p95 latency (from `http_requests_total` /
  `http_request_duration_ms` — emitted once `metricsMiddleware` is wired; see
  docs/OBSERVABILITY.md rootLevelNeed).
- **Product/SLO (follow-up emitters, SPEC §16/§18/§10/§20):** processing-job
  queue depth + age, failed-job rate, score flag rate, IAP verification
  failures, R2 error rate. The alert rules for these are present-but-commented;
  enable each once its module emits the series through the metrics seam.

## Wire-up (operator / deploy)
1. Set `METRICS_TOKEN` (host secret store) so `/health/metrics` is guarded, and
   restrict it by network ACL — do not expose publicly.
2. Point the scraper at `/health/metrics?format=prometheus`
   (`prometheus.scrape.example.yml`), substituting `<DOMAIN>` + the token.
3. Load `alerts.rules.example.yml`; set Alertmanager routing (PagerDuty/Slack/
   email) in the host secret store. **Alert routing is GATED** — owner provides
   the on-call destination + keys.
4. Register the `healthchecks.json` probes with the chosen uptime provider.
5. To forward metrics/errors to a real backend, call `initMetrics()` /
   `initErrorReporter()` at API boot with a concrete sink/transport.

## Hard rules
- No secrets in this directory. Tokens/DSNs come from the deploy env
  (`infrastructure/env/env.production.example`) or the host secret store.
- Monitoring observes real signals only — no synthetic "all green". `/health/ready`
  reports a down dependency honestly (503), as verified in local testing.
