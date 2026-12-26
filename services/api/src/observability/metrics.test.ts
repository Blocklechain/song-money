/**
 * Metrics sink tests — the in-memory dev collector accumulates counters,
 * gauges and latency histograms, estimates quantiles over its bounded sample
 * window, and exports Prometheus text.
 */
import { describe, it, expect } from "vitest";
import {
  createInMemoryMetricsSink,
  createNoopMetricsSink,
  initMetrics,
  readableMetrics,
} from "./metrics.js";

describe("in-memory metrics sink", () => {
  it("accumulates counters per label series", () => {
    const s = createInMemoryMetricsSink();
    s.increment("reqs", 1, { route: "/a" });
    s.increment("reqs", 2, { route: "/a" });
    s.increment("reqs", 5, { route: "/b" });
    const snap = s.snapshot();
    expect(snap.counters.find((c) => c.labels.route === "/a")!.value).toBe(3);
    expect(snap.counters.find((c) => c.labels.route === "/b")!.value).toBe(5);
  });

  it("keeps the latest gauge value", () => {
    const s = createInMemoryMetricsSink();
    s.gauge("queue_depth", 10);
    s.gauge("queue_depth", 4);
    expect(s.snapshot().gauges[0]!.value).toBe(4);
  });

  it("summarises a histogram with min/max/mean/quantiles", () => {
    const s = createInMemoryMetricsSink();
    for (let i = 1; i <= 100; i++) s.observe("latency", i);
    const h = s.snapshot().histograms[0]!;
    expect(h.count).toBe(100);
    expect(h.min).toBe(1);
    expect(h.max).toBe(100);
    expect(h.mean).toBeCloseTo(50.5, 1);
    expect(h.p50).toBeGreaterThan(45);
    expect(h.p50).toBeLessThan(56);
    expect(h.p99).toBeGreaterThanOrEqual(h.p95);
  });

  it("ignores non-finite values", () => {
    const s = createInMemoryMetricsSink();
    s.increment("x", Number.NaN);
    s.observe("y", Number.POSITIVE_INFINITY);
    expect(s.snapshot().counters).toHaveLength(0);
    expect(s.snapshot().histograms).toHaveLength(0);
  });

  it("exports Prometheus text with quantile labels", () => {
    const s = createInMemoryMetricsSink();
    s.increment("http_requests_total", 2, { route: "/a", status: "2xx" });
    s.observe("http_request_duration_ms", 7, { route: "/a" });
    const text = s.prometheus();
    expect(text).toContain('http_requests_total{route="/a",status="2xx"} 2');
    expect(text).toContain("http_request_duration_ms_count");
    expect(text).toMatch(/quantile="0\.95"/);
  });
});

describe("sink selection", () => {
  it("noop sink never exposes a snapshot", () => {
    initMetrics(createNoopMetricsSink());
    expect(readableMetrics()).toBeNull();
  });

  it("in-memory sink is detected as readable", () => {
    initMetrics(createInMemoryMetricsSink());
    expect(readableMetrics()).not.toBeNull();
  });
});
