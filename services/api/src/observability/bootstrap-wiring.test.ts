/**
 * Bootstrap wiring test (SPEC §21): proves the per-request metrics middleware is
 * actually installed by `createApp()`, so `GET /health/metrics` reflects real
 * traffic rather than an empty snapshot. This is the integration-lead wiring
 * called out in docs/OBSERVABILITY.md — regression-guarded here.
 */
import { describe, it, expect, beforeEach } from "vitest";
import { createApp } from "../index.js";
import { initMetrics, createInMemoryMetricsSink } from "./metrics.js";

function setBootEnv() {
  // createApp() → loadConfig() requires these; initDb only constructs a client
  // (no network) so dummy values are fine for a liveness/metrics probe.
  process.env.SUPABASE_URL = "http://localhost:54321";
  process.env.SUPABASE_ANON_KEY = "dev-anon";
  process.env.SUPABASE_SERVICE_ROLE_KEY = "dev-service";
  process.env.LOG_LEVEL = "error";
}

describe("createApp wires the metrics middleware", () => {
  beforeEach(() => {
    setBootEnv();
    initMetrics(createInMemoryMetricsSink());
  });

  it("records http request metrics so /health/metrics is non-empty after traffic", async () => {
    const app = await createApp();

    // Drive one request through the (DB-free) liveness probe.
    const live = await app.request("/health/live");
    expect(live.status).toBe(200);

    const res = await app.request("/health/metrics");
    expect(res.status).toBe(200);
    const body = (await res.json()) as { counters: { name: string; value: number }[] };
    const reqCounter = body.counters.find((c) => c.name === "http_requests_total");
    expect(reqCounter, "http_requests_total must be present once middleware is wired").toBeDefined();
    expect(reqCounter!.value).toBeGreaterThanOrEqual(1);
  });
});
