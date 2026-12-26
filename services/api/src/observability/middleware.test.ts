/**
 * Metrics middleware tests — records a request counter + latency histogram on
 * success, and on a 5xx error forwards to the error reporter AND re-throws so
 * the global error handler is preserved.
 */
import { describe, it, expect, beforeEach } from "vitest";
import { Hono } from "hono";
import { AppError } from "@songmoney/shared";
import type { AppEnv } from "../auth-middleware.js";
import { metricsMiddleware } from "./middleware.js";
import { initMetrics, createInMemoryMetricsSink, type ReadableMetricsSink } from "./metrics.js";
import { initErrorReporter, type ErrorReporter } from "./errors.js";

let sink: ReadableMetricsSink;
let captured: Array<{ error: unknown; context?: Record<string, unknown> }>;

beforeEach(() => {
  sink = createInMemoryMetricsSink();
  initMetrics(sink);
  captured = [];
  const reporter: ErrorReporter = {
    capture(error, context) {
      captured.push({ error, context: context as Record<string, unknown> });
    },
  };
  initErrorReporter(reporter);
});

function app() {
  const a = new Hono<AppEnv>();
  a.use("*", metricsMiddleware());
  a.get("/catalog/:id", (c) => c.json({ id: c.req.param("id") }));
  a.get("/boom", () => {
    throw AppError.internal("kaboom");
  });
  a.onError((e, c) => c.json({ error: (e as Error).message }, 500));
  return a;
}

describe("metricsMiddleware", () => {
  it("records a 2xx request with the matched route pattern (not the raw id)", async () => {
    const res = await app().request("/catalog/abc-123");
    expect(res.status).toBe(200);
    const snap = sink.snapshot();
    const counter = snap.counters.find((c) => c.name === "http_requests_total")!;
    expect(counter.labels.route).toBe("/catalog/:id");
    expect(counter.labels.status).toBe("2xx");
    expect(counter.value).toBe(1);
    expect(snap.histograms.find((h) => h.name === "http_request_duration_ms")!.count).toBe(1);
  });

  it("captures a 5xx error, labels it 5xx, and re-throws to the global handler", async () => {
    const res = await app().request("/boom");
    expect(res.status).toBe(500);
    expect(captured).toHaveLength(1);
    const counter = sink.snapshot().counters.find((c) => c.labels.route === "/boom")!;
    expect(counter.labels.status).toBe("5xx");
  });
});
