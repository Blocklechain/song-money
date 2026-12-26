/**
 * Analytics metric presentation metadata (SPEC §12). PURE — no React, no IO, no
 * server calls. The dashboard renders SERVER aggregates only (SPEC §16); this
 * module never computes a total, it only decides how a server-provided number is
 * LABELLED and FORMATTED.
 *
 * Two metric groups matter for the dashboard:
 *   - COUNT_METRICS      — the 11 metrics that roll up 1:1 from a recorded event
 *                          kind (`EVENT_KIND_TO_METRIC` in contracts). Only these
 *                          are valid for the `/analytics/timeseries` query: the
 *                          derived metrics below are NOT stored as daily rows, so
 *                          asking the time series for them would return all-zero
 *                          gap-filled points, which would be dishonest.
 *   - DERIVED tiles      — `unique_listeners` (a distinct-user count carried as its
 *                          own summary field) and `completion_rate` (computed by
 *                          the server from completed/started). Shown as tiles only.
 */
import { EVENT_KIND_TO_METRIC, type AnalyticsMetricKind } from "@songmoney/contracts";

/** How a metric's value is formatted for display. */
export type MetricFormat = "count" | "rate";

export interface MetricMeta {
  key: AnalyticsMetricKind;
  /** Human label (sentence case, no trailing colon). */
  label: string;
  /** Short label for dense axes / legends. */
  short: string;
  format: MetricFormat;
  /** One-line, honest description for tile/aria hints. */
  hint: string;
  /**
   * True for an outbound-link metric. SPEC §12: a click is a PLATFORM-OBSERVED
   * click — never claimed to have caused a stream/follow/purchase.
   */
  outboundLink?: boolean;
}

/**
 * The count metrics that roll up from a recorded event kind, in the canonical
 * contract order (`EVENT_KIND_TO_METRIC` values, de-duplicated). These — and only
 * these — are valid `/analytics/timeseries` metrics.
 */
export const COUNT_METRICS: readonly AnalyticsMetricKind[] = Array.from(
  new Set(Object.values(EVENT_KIND_TO_METRIC)),
) as AnalyticsMetricKind[];

/** True when a metric has a stored daily aggregate (valid for the time series). */
export function isCountMetric(metric: AnalyticsMetricKind): boolean {
  return COUNT_METRICS.includes(metric);
}

export const METRIC_META: Readonly<Record<AnalyticsMetricKind, MetricMeta>> = {
  impressions: {
    key: "impressions",
    label: "Impressions",
    short: "Impressions",
    format: "count",
    hint: "Times a song or campaign card was shown in a surface.",
  },
  page_views: {
    key: "page_views",
    label: "Page views",
    short: "Page views",
    format: "count",
    hint: "In-game campaign or artist page opens.",
  },
  preview_plays: {
    key: "preview_plays",
    label: "Preview plays",
    short: "Previews",
    format: "count",
    hint: "Preview clips played.",
  },
  unique_listeners: {
    key: "unique_listeners",
    label: "Unique listeners",
    short: "Unique",
    format: "count",
    hint: "Distinct players who started a gameplay attempt. Privacy-aggregated — never per-user.",
  },
  unlocks: {
    key: "unlocks",
    label: "Unlocks",
    short: "Unlocks",
    format: "count",
    hint: "Songs unlocked (free or with a token).",
  },
  gameplay_starts: {
    key: "gameplay_starts",
    label: "Gameplay starts",
    short: "Starts",
    format: "count",
    hint: "Gameplay attempts begun.",
  },
  completed_plays: {
    key: "completed_plays",
    label: "Completed plays",
    short: "Completed",
    format: "count",
    hint: "Gameplay attempts played to the end.",
  },
  completion_rate: {
    key: "completion_rate",
    label: "Completion rate",
    short: "Completion",
    format: "rate",
    hint: "Completed plays ÷ gameplay starts, computed server-side.",
  },
  repeat_plays: {
    key: "repeat_plays",
    label: "Repeat plays",
    short: "Repeats",
    format: "count",
    hint: "Repeat plays by returning listeners.",
  },
  campaign_participation: {
    key: "campaign_participation",
    label: "Campaign participation",
    short: "Participation",
    format: "count",
    hint: "Players who joined or progressed a campaign goal.",
  },
  spotify_link_clicks: {
    key: "spotify_link_clicks",
    label: "Spotify link clicks",
    short: "Spotify",
    format: "count",
    hint: "Spotify link clicks observed on-platform — not streams, follows, or purchases.",
    outboundLink: true,
  },
  soundcloud_link_clicks: {
    key: "soundcloud_link_clicks",
    label: "SoundCloud link clicks",
    short: "SoundCloud",
    format: "count",
    hint: "SoundCloud link clicks observed on-platform — not streams, follows, or purchases.",
    outboundLink: true,
  },
  profile_views: {
    key: "profile_views",
    label: "Profile views",
    short: "Profile",
    format: "count",
    hint: "Artist profile views.",
  },
  // Not surfaced as an aggregate tile (the summary endpoint does not compute it);
  // it appears only in the per-song breakdown. Kept here so the record is total.
  average_score: {
    key: "average_score",
    label: "Average score",
    short: "Avg score",
    format: "count",
    hint: "Mean recomputed score over the range (per-song breakdown only).",
  },
};

/**
 * The tiles shown in the aggregate summary, in reading order (SPEC §12). Every
 * one is sourced from the server summary; a metric the server did not return is
 * shown as a true zero (zero means zero — never fabricated).
 */
export const SUMMARY_TILE_ORDER: readonly AnalyticsMetricKind[] = [
  "gameplay_starts",
  "completed_plays",
  "completion_rate",
  "unique_listeners",
  "unlocks",
  "repeat_plays",
  "impressions",
  "page_views",
  "preview_plays",
  "profile_views",
  "campaign_participation",
  "spotify_link_clicks",
  "soundcloud_link_clicks",
];

/** Default metrics selected in the time-series panel (a readable handful). */
export const DEFAULT_TIMESERIES_METRICS: readonly AnalyticsMetricKind[] = [
  "gameplay_starts",
  "completed_plays",
  "unlocks",
  "profile_views",
];

/** Compact integer display: 1,284 / 12.9K / 4.2M (SPEC §12 / dataviz figures). */
export function formatCount(value: number): string {
  if (!Number.isFinite(value)) return "—";
  const n = Math.round(value);
  const abs = Math.abs(n);
  if (abs < 10_000) return n.toLocaleString("en-US");
  if (abs < 1_000_000) return `${trim(n / 1_000)}K`;
  if (abs < 1_000_000_000) return `${trim(n / 1_000_000)}M`;
  return `${trim(n / 1_000_000_000)}B`;
}

/** Full integer with grouping (axis ticks, table cells under 1,000,000). */
export function formatFull(value: number): string {
  if (!Number.isFinite(value)) return "—";
  return Math.round(value).toLocaleString("en-US");
}

/** A rate in 0..1 as a one-decimal percent. */
export function formatRate(value: number): string {
  if (!Number.isFinite(value)) return "—";
  const pct = Math.max(0, Math.min(1, value)) * 100;
  return `${trim(pct)}%`;
}

/** Format a value by its metric's format. */
export function formatMetric(metric: AnalyticsMetricKind, value: number): string {
  return METRIC_META[metric].format === "rate" ? formatRate(value) : formatCount(value);
}

function trim(n: number): string {
  // One decimal, but drop a trailing ".0".
  const r = Math.round(n * 10) / 10;
  return Number.isInteger(r) ? String(r) : r.toFixed(1);
}
