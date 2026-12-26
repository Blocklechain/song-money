/**
 * ANALYTICS pure rule helpers (SPEC §12, §17). Deterministic, side-effect-free
 * date-range + aggregation math, shared with the contracts fold so the async
 * aggregation job and any client recompute never drift. NO IO here.
 */
import {
  completionRate,
  foldEventsToAggregate,
  type AnalyticsEventInput,
  type AnalyticsGranularity,
  type AnalyticsMetricKind,
  type Difficulty,
} from "@songmoney/contracts";

export { completionRate, foldEventsToAggregate };

const DAY_MS = 86_400_000;

/** The UTC day (`YYYY-MM-DD`) an ISO timestamp falls in. */
export function bucketDay(iso: string): string {
  return iso.slice(0, 10);
}

/**
 * Pure: enumerate every UTC day in an inclusive `YYYY-MM-DD` range. Caps the span
 * so a pathological range can't allocate without bound (the route also validates).
 */
export function enumerateDays(from: string, to: string, maxDays = 400): string[] {
  const start = Date.parse(`${from}T00:00:00.000Z`);
  const end = Date.parse(`${to}T00:00:00.000Z`);
  if (Number.isNaN(start) || Number.isNaN(end) || end < start) return [];
  const days: string[] = [];
  for (let t = start; t <= end && days.length < maxDays; t += DAY_MS) {
    days.push(new Date(t).toISOString().slice(0, 10));
  }
  return days;
}

/**
 * Pure: the bucket key a given UTC day rolls up into for a granularity. `day` is
 * the day itself; `week` is the ISO-week Monday; `month` is the first of the
 * month. Deterministic so a time series buckets identically everywhere.
 */
export function bucketPeriod(day: string, granularity: AnalyticsGranularity): string {
  if (granularity === "day") return day;
  if (granularity === "month") return `${day.slice(0, 7)}-01`;
  // week → the Monday of that ISO week (UTC).
  const t = Date.parse(`${day}T00:00:00.000Z`);
  const dow = (new Date(t).getUTCDay() + 6) % 7; // 0 = Monday
  return new Date(t - dow * DAY_MS).toISOString().slice(0, 10);
}

/**
 * Pure: fold stored per-day aggregate rows into a flat `metric → total` record
 * over a range. Derived metrics (`completion_rate`) are computed from their count
 * inputs by the caller; this only sums the count metrics it is given.
 */
export function summarizeAggregates(
  rows: ReadonlyArray<{ metric: AnalyticsMetricKind; value: number }>,
): Partial<Record<AnalyticsMetricKind, number>> {
  const out: Partial<Record<AnalyticsMetricKind, number>> = {};
  for (const r of rows) {
    out[r.metric] = (out[r.metric] ?? 0) + r.value;
  }
  // Derive completion_rate if both inputs are present (SPEC §12).
  if (out.gameplay_starts !== undefined) {
    out.completion_rate = completionRate(out.completed_plays ?? 0, out.gameplay_starts);
  }
  return out;
}

/* ========================================================================== *
 * Ingest dedupe (SPEC §20 "batch analytics" / dedupe identical)
 * ========================================================================== */

/**
 * Pure: the identity key for an ingest event. Two events are "identical" when
 * their kind, every subject id, and their (order-insensitive) props match. The
 * acting user is stamped once per batch by the server, so it is intentionally
 * NOT part of this key — a batch is always one principal.
 */
export function canonicalEventKey(e: AnalyticsEventInput): string {
  const props = e.props ?? {};
  const propKey = JSON.stringify(
    Object.keys(props)
      .sort()
      .map((k) => [k, (props as Record<string, unknown>)[k]]),
  );
  return [e.kind, e.song_id ?? "", e.campaign_id ?? "", e.artist_id ?? "", propKey].join("\u0000");
}

/**
 * Pure: collapse identical events in a batch, keeping first occurrence order
 * (SPEC §20 — dedupe identical events so a retried/duplicated beacon never
 * double-counts). Returns the de-duplicated list; `recordEvents` folds the
 * dropped count into its ack.
 */
export function dedupeEvents(events: ReadonlyArray<AnalyticsEventInput>): AnalyticsEventInput[] {
  const seen = new Set<string>();
  const out: AnalyticsEventInput[] = [];
  for (const e of events) {
    const key = canonicalEventKey(e);
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(e);
  }
  return out;
}

/* ========================================================================== *
 * Breakdown distributions (SPEC §12 difficulty + score distribution)
 * ========================================================================== */

/** The difficulty tiers, in display order (mirrors the chart `Difficulty`). */
export const DIFFICULTIES: readonly Difficulty[] = ["easy", "medium", "hard"];

/**
 * Pure: count completed plays per difficulty (SPEC §12 difficulty distribution).
 * Always returns all three tiers (zero-filled) so a chart renders a stable axis.
 */
export function difficultyDistribution(
  difficulties: ReadonlyArray<Difficulty>,
): Record<Difficulty, number> {
  const out = { easy: 0, medium: 0, hard: 0 } as Record<Difficulty, number>;
  for (const d of difficulties) {
    if (d === "easy" || d === "medium" || d === "hard") out[d] += 1;
  }
  return out;
}

/** One labeled, inclusive score band. Last band is open-ended (`+`). */
export interface ScoreBand {
  label: string;
  /** Inclusive lower bound. */
  min: number;
  /** Exclusive upper bound, or null for the open top band. */
  max: number | null;
}

/** Default score bands (0..1,000,000 max_score domain, 200k-wide + overflow). */
export const DEFAULT_SCORE_BANDS: readonly ScoreBand[] = [
  { label: "0–199,999", min: 0, max: 200_000 },
  { label: "200,000–399,999", min: 200_000, max: 400_000 },
  { label: "400,000–599,999", min: 400_000, max: 600_000 },
  { label: "600,000–799,999", min: 600_000, max: 800_000 },
  { label: "800,000–999,999", min: 800_000, max: 1_000_000 },
  { label: "1,000,000+", min: 1_000_000, max: null },
];

/**
 * Pure: bucket recomputed scores into the ordered bands (SPEC §12 score
 * distribution). Every band is returned (zero-filled) so the series is gap-free;
 * a negative score (never produced by the recompute) is clamped into band 0.
 */
export function scoreDistribution(
  scores: ReadonlyArray<number>,
  bands: readonly ScoreBand[] = DEFAULT_SCORE_BANDS,
): Array<{ bucket: string; count: number }> {
  const counts = bands.map(() => 0);
  for (const raw of scores) {
    const s = Number.isFinite(raw) ? Math.max(0, raw) : 0;
    let idx = bands.findIndex((b) => s >= b.min && (b.max === null || s < b.max));
    if (idx < 0) idx = bands.length - 1; // above all finite bands → top band
    counts[idx] = (counts[idx] ?? 0) + 1;
  }
  return bands.map((b, i) => ({ bucket: b.label, count: counts[i]! }));
}

/** Pure: integer mean (rounded) of a list, 0 for an empty list. */
export function meanScore(scores: ReadonlyArray<number>): number {
  if (scores.length === 0) return 0;
  const sum = scores.reduce((a, b) => a + b, 0);
  return Math.round(sum / scores.length);
}
