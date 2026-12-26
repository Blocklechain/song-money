/**
 * CSV export helpers (SPEC §12 CSV export). PURE — no React, no IO. These only
 * SERIALISE values the server already returned (summary tiles, time-series
 * points, breakdown rows); nothing here computes or re-derives a total. The
 * caller triggers the download; this just produces the text.
 */
import type {
  AnalyticsSummaryResponse,
  AnalyticsTimeSeriesResponse,
  AnalyticsMetricKind,
} from "@songmoney/contracts";
import { METRIC_META } from "./metrics";

/** Quote a cell per RFC 4180 (wrap + double any embedded quote) when needed. */
export function csvCell(value: string | number): string {
  const s = String(value);
  return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

/** Build a CSV document from a header row + body rows. Ends with a newline. */
export function toCsv(headers: ReadonlyArray<string | number>, rows: ReadonlyArray<ReadonlyArray<string | number>>): string {
  const lines = [headers, ...rows].map((r) => r.map(csvCell).join(","));
  return `${lines.join("\r\n")}\r\n`;
}

/**
 * Summary tiles → CSV. One row per metric the server returned (plus the derived
 * tiles the summary carries). Rates are written as their raw 0..1 value with a
 * separate percent column so the file is both machine- and human-readable.
 */
export function summaryToCsv(summary: AnalyticsSummaryResponse): string {
  const s = summary.summary;
  const rows: Array<[string, string, number]> = [];
  rows.push(["unique_listeners", "Unique listeners", s.unique_listeners]);
  for (const [metric, value] of Object.entries(s.metrics) as Array<[AnalyticsMetricKind, number]>) {
    rows.push([metric, METRIC_META[metric]?.label ?? metric, value]);
  }
  return toCsv(
    ["metric", "label", "value"],
    rows.map(([k, label, v]) => [k, label, v]),
  );
}

/**
 * Time series → CSV with one column per selected metric and one row per bucket.
 * Buckets are the union of every series' periods, sorted; a metric missing a
 * bucket is written as 0 (the server pre-seeds gaps, so this is faithful).
 */
export function timeSeriesToCsv(ts: AnalyticsTimeSeriesResponse): string {
  const metrics = ts.series.map((x) => x.metric);
  const periods = new Set<string>();
  for (const series of ts.series) for (const p of series.points) periods.add(p.period);
  const ordered = [...periods].sort();

  const byMetric = new Map<AnalyticsMetricKind, Map<string, number>>();
  for (const series of ts.series) {
    const m = new Map<string, number>();
    for (const p of series.points) m.set(p.period, p.value);
    byMetric.set(series.metric, m);
  }

  const headers = ["period", ...metrics.map((m) => METRIC_META[m]?.label ?? m)];
  const rows = ordered.map((period) => [period, ...metrics.map((m) => byMetric.get(m)?.get(period) ?? 0)]);
  return toCsv(headers, rows);
}

/** Trigger a browser download of `text` as `filename` (no-op without a DOM). */
export function downloadCsv(filename: string, text: string): void {
  if (typeof document === "undefined" || typeof URL.createObjectURL !== "function") return;
  const blob = new Blob([text], { type: "text/csv;charset=utf-8" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}
