/**
 * Metrics seam (SPEC §20 performance / §21 phase-7 "monitoring"). A tiny,
 * dependency-free, PLUGGABLE recorder so the API emits counters / gauges /
 * latency histograms without binding to any one vendor.
 *
 * LABELLED DEV ADAPTER (SPEC §24). The default sink is an in-process
 * `InMemoryMetricsSink` so `/health/metrics` returns real numbers on a laptop
 * with no external collector. In production an operator calls `initMetrics()`
 * with a sink that forwards to their real backend (statsd / Prometheus push /
 * OTel) — see infrastructure/monitoring/README.md. Nothing here pretends to be
 * a production collector; it is explicitly the dev/no-op seam.
 *
 * This module is ADDITIVE: it is imported by the `health` API module and by the
 * optional `metricsMiddleware` (observability/middleware.ts). It does not touch
 * the bootstrap or any existing feature module.
 */

/** A label set kept deliberately low-cardinality (method, route, status class). */
export type MetricLabels = Readonly<Record<string, string>>;

/** The pluggable recorder port. Implementations must be cheap + never throw. */
export interface MetricsSink {
  /** Add `value` (default 1) to a monotonic counter. */
  increment(name: string, value?: number, labels?: MetricLabels): void;
  /** Record one observation of a distribution (e.g. a request duration in ms). */
  observe(name: string, value: number, labels?: MetricLabels): void;
  /** Set the current value of a gauge (e.g. queue depth). */
  gauge(name: string, value: number, labels?: MetricLabels): void;
}

/** A point-in-time view of everything an in-memory sink has accumulated. */
export interface MetricsSnapshot {
  readonly collectedAt: string;
  readonly counters: ReadonlyArray<{ name: string; labels: MetricLabels; value: number }>;
  readonly gauges: ReadonlyArray<{ name: string; labels: MetricLabels; value: number }>;
  readonly histograms: ReadonlyArray<{
    name: string;
    labels: MetricLabels;
    count: number;
    sum: number;
    min: number;
    max: number;
    mean: number;
    p50: number;
    p95: number;
    p99: number;
  }>;
}

/** An in-memory sink can also be snapshotted / exported. */
export interface ReadableMetricsSink extends MetricsSink {
  snapshot(): MetricsSnapshot;
  /** Prometheus text-exposition (v0.0.4) of the current snapshot. */
  prometheus(): string;
  reset(): void;
}

// --- helpers -----------------------------------------------------------------

/** Stable key for a (name, labels) series so the same series accumulates. */
function seriesKey(name: string, labels: MetricLabels): string {
  const keys = Object.keys(labels).sort();
  const parts = keys.map((k) => `${k}=${labels[k]}`);
  return parts.length ? `${name}{${parts.join(",")}}` : name;
}

function quantile(sorted: number[], q: number): number {
  if (sorted.length === 0) return 0;
  if (sorted.length === 1) return sorted[0]!;
  const pos = (sorted.length - 1) * q;
  const lo = Math.floor(pos);
  const hi = Math.ceil(pos);
  if (lo === hi) return sorted[lo]!;
  const frac = pos - lo;
  return sorted[lo]! * (1 - frac) + sorted[hi]! * frac;
}

// --- in-memory sink (the default, labelled dev adapter) ----------------------

interface HistogramState {
  name: string;
  labels: MetricLabels;
  count: number;
  sum: number;
  min: number;
  max: number;
  /** Bounded reservoir of recent samples for quantile estimation. */
  samples: number[];
}

const MAX_SAMPLES = 2048;

/**
 * Process-local accumulator. Bounded memory: histogram samples are capped at
 * {@link MAX_SAMPLES} per series (a simple ring), so a long-running process
 * cannot grow this without bound. Quantiles are therefore an estimate over the
 * most recent window — honest and clearly an in-process dev aid, not a TSDB.
 */
export function createInMemoryMetricsSink(): ReadableMetricsSink {
  const counters = new Map<string, { name: string; labels: MetricLabels; value: number }>();
  const gauges = new Map<string, { name: string; labels: MetricLabels; value: number }>();
  const histograms = new Map<string, HistogramState>();

  return {
    increment(name, value = 1, labels = {}) {
      if (!Number.isFinite(value)) return;
      const key = seriesKey(name, labels);
      const cur = counters.get(key);
      if (cur) cur.value += value;
      else counters.set(key, { name, labels, value });
    },
    gauge(name, value, labels = {}) {
      if (!Number.isFinite(value)) return;
      gauges.set(seriesKey(name, labels), { name, labels, value });
    },
    observe(name, value, labels = {}) {
      if (!Number.isFinite(value)) return;
      const key = seriesKey(name, labels);
      let h = histograms.get(key);
      if (!h) {
        h = { name, labels, count: 0, sum: 0, min: value, max: value, samples: [] };
        histograms.set(key, h);
      }
      h.count += 1;
      h.sum += value;
      h.min = Math.min(h.min, value);
      h.max = Math.max(h.max, value);
      if (h.samples.length < MAX_SAMPLES) h.samples.push(value);
      else h.samples[h.count % MAX_SAMPLES] = value; // overwrite oldest-ish slot
    },
    snapshot(): MetricsSnapshot {
      return {
        collectedAt: new Date().toISOString(),
        counters: [...counters.values()].map((c) => ({ ...c })),
        gauges: [...gauges.values()].map((g) => ({ ...g })),
        histograms: [...histograms.values()].map((h) => {
          const sorted = [...h.samples].sort((a, b) => a - b);
          return {
            name: h.name,
            labels: h.labels,
            count: h.count,
            sum: h.sum,
            min: h.min,
            max: h.max,
            mean: h.count ? h.sum / h.count : 0,
            p50: quantile(sorted, 0.5),
            p95: quantile(sorted, 0.95),
            p99: quantile(sorted, 0.99),
          };
        }),
      };
    },
    prometheus(): string {
      const lines: string[] = [];
      const labelStr = (labels: MetricLabels): string => {
        const keys = Object.keys(labels).sort();
        if (!keys.length) return "";
        return `{${keys.map((k) => `${k}="${String(labels[k]).replace(/"/g, '\\"')}"`).join(",")}}`;
      };
      for (const c of counters.values()) lines.push(`${c.name}${labelStr(c.labels)} ${c.value}`);
      for (const g of gauges.values()) lines.push(`${g.name}${labelStr(g.labels)} ${g.value}`);
      for (const h of this.snapshot().histograms) {
        lines.push(`${h.name}_count${labelStr(h.labels)} ${h.count}`);
        lines.push(`${h.name}_sum${labelStr(h.labels)} ${h.sum}`);
        const withQ = (q: string, v: number): string =>
          `${h.name}${labelStr({ ...h.labels, quantile: q })} ${v}`;
        lines.push(withQ("0.5", h.p50));
        lines.push(withQ("0.95", h.p95));
        lines.push(withQ("0.99", h.p99));
      }
      return lines.join("\n") + (lines.length ? "\n" : "");
    },
    reset() {
      counters.clear();
      gauges.clear();
      histograms.clear();
    },
  };
}

/** A sink that drops everything — the zero-overhead production default when no collector is wired. */
export function createNoopMetricsSink(): MetricsSink {
  return {
    increment() {},
    observe() {},
    gauge() {},
  };
}

// --- process-wide singleton --------------------------------------------------

let sink: MetricsSink = createInMemoryMetricsSink();

/** Replace the process metrics sink (call once at boot to wire a real backend). */
export function initMetrics(next: MetricsSink): void {
  sink = next;
}

/** The current metrics sink. */
export function metrics(): MetricsSink {
  return sink;
}

/** The current sink as a {@link ReadableMetricsSink}, or null if it cannot be read (e.g. a forwarding sink). */
export function readableMetrics(): ReadableMetricsSink | null {
  const s = sink as Partial<ReadableMetricsSink>;
  return typeof s.snapshot === "function" && typeof s.prometheus === "function"
    ? (sink as ReadableMetricsSink)
    : null;
}
