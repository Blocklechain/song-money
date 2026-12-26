/**
 * HEALTH route tests (SPEC §21 monitoring). Liveness never touches the DB;
 * readiness is driven by injected stub checks so the HTTP surface is proven
 * without a live Postgres; metrics expose the in-process snapshot + honour the
 * optional bearer guard.
 */
import { describe, it, expect } from "vitest";
import { Hono } from "hono";
import type { AppEnv } from "../../auth-middleware.js";
import { createHealthRouter } from "./routes.js";
import type { ReadinessCheck } from "../../observability/readiness.js";
import { initMetrics, createInMemoryMetricsSink } from "../../observability/metrics.js";

function app(router: Hono<AppEnv>) {
  const a = new Hono<AppEnv>();
  a.route("/health", router);
  return a;
}

const okCheck = (name: string): ReadinessCheck => ({ name, run: async () => ({ ok: true }) });
const failCheck = (name: string, critical = true): ReadinessCheck => ({
  name,
  critical,
  run: async () => ({ ok: false, detail: "down" }),
});

describe("GET /health/live", () => {
  it("is 200 and dependency-free", async () => {
    const res = await app(createHealthRouter({ checks: [] })).request("/health/live");
    expect(res.status).toBe(200);
    const body = (await res.json()) as { status: string; check: string; uptimeSeconds: number };
    expect(body.status).toBe("ok");
    expect(body.check).toBe("live");
    expect(body.uptimeSeconds).toBeGreaterThanOrEqual(0);
  });
});

describe("GET /health/ready", () => {
  it("is 200 when every critical check passes", async () => {
    const res = await app(createHealthRouter({ checks: [okCheck("database")] })).request("/health/ready");
    expect(res.status).toBe(200);
    const body = (await res.json()) as { status: string; ready: boolean; checks: unknown[] };
    expect(body.ready).toBe(true);
    expect(body.status).toBe("ready");
    expect(body.checks).toHaveLength(1);
  });

  it("is 503 when a critical check fails", async () => {
    const res = await app(
      createHealthRouter({ checks: [okCheck("cache"), failCheck("database")] }),
    ).request("/health/ready");
    expect(res.status).toBe(503);
    const body = (await res.json()) as { ready: boolean };
    expect(body.ready).toBe(false);
  });

  it("stays 200 when only a non-critical check fails", async () => {
    const res = await app(
      createHealthRouter({ checks: [okCheck("database"), failCheck("storage", false)] }),
    ).request("/health/ready");
    expect(res.status).toBe(200);
  });
});

describe("GET /health/metrics", () => {
  it("returns the in-process snapshot as JSON", async () => {
    const sink = createInMemoryMetricsSink();
    sink.increment("http_requests_total", 3, { route: "/catalog" });
    sink.observe("http_request_duration_ms", 12, { route: "/catalog" });
    initMetrics(sink);
    const res = await app(createHealthRouter({ checks: [] })).request("/health/metrics");
    expect(res.status).toBe(200);
    const body = (await res.json()) as { counters: { name: string; value: number }[] };
    expect(body.counters.find((c) => c.name === "http_requests_total")!.value).toBe(3);
  });

  it("renders Prometheus text when asked", async () => {
    const sink = createInMemoryMetricsSink();
    sink.increment("http_requests_total", 1, { route: "/x" });
    initMetrics(sink);
    const res = await app(createHealthRouter({ checks: [] })).request("/health/metrics?format=prometheus");
    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toContain("text/plain");
    expect(await res.text()).toContain("http_requests_total");
  });

  it("requires the bearer token when one is configured", async () => {
    initMetrics(createInMemoryMetricsSink());
    const router = createHealthRouter({ checks: [], metricsToken: "secret" });
    const denied = await app(router).request("/health/metrics");
    expect(denied.status).toBe(401);
    const allowed = await app(router).request("/health/metrics", {
      headers: { authorization: "Bearer secret" },
    });
    expect(allowed.status).toBe(200);
  });
});
