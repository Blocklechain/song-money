/**
 * ARTIST ANALYTICS domain contracts (SPEC §12, Phase 6). The professional
 * dashboard that proves a campaign's promotional value: impressions, page views,
 * preview plays, unique listeners, unlocks, gameplay starts/completions,
 * completion rate, repeat plays, campaign participation, Spotify/SoundCloud link
 * clicks and profile views — with date-range filtering, time-series, and
 * per-song / per-campaign breakdowns.
 *
 * SERVER IS THE SOLE AUTHORITY. Analytics events are SERVER-RECORDED FACTS: the
 * server stamps the occurrence (occurred_at) and the subject ids; it never trusts
 * a client-reported TOTAL or aggregate. Clients (or server flows) report at most
 * ONE discrete event occurrence; all counts/rates are computed server-side from
 * the raw `analytics_events` stream (SPEC §12). Raw events are never publicly
 * readable (service-role only — RLS). Aggregates are privacy-safe: counts only,
 * never per-user rows (SPEC §12 "aggregate for privacy").
 *
 * This file also holds the PURE aggregation fold (`foldEventsToAggregate`,
 * `completionRate`) so the async aggregation job (server) and any client-side
 * recomputation use byte-identical math and never drift.
 *
 * NOTE (SPEC §12): analytics never claim an outbound link click CAUSED a stream,
 * follow, or purchase — a `spotify_link_click` is a platform-observed click, not
 * an external conversion. Keep that distinction in any derived metric.
 *
 * Additive: composes Uuid/IsoTimestamp and the chart `Difficulty`. Redefines
 * nothing. snake_case mirrors `analytics_events` / `analytics_aggregates` (0001,
 * with the canonical event-kind CHECK aligned in 0009).
 */
import { z } from "zod";
import { IsoTimestamp, Uuid } from "./common.js";
import { Difficulty } from "./chart.js";

/* ========================================================================== *
 * Event kinds (the raw, server-recorded occurrences — SPEC §12)
 * ========================================================================== */

/**
 * The discrete analytics events the platform records (SPEC §12). Canonical names
 * — the SINGLE source of truth for `analytics_events.event_type` (0009 aligns the
 * DB CHECK to exactly these). Derived figures (completion rate, averages, score
 * distribution) are NOT events — they are computed from these (see metrics below).
 *
 *  - `impression`             — a song/campaign card was shown in a surface.
 *  - `page_view`              — an in-game campaign/artist page was opened.
 *  - `song_preview`           — a preview clip was played.
 *  - `unlock`                 — a song was unlocked (free or token).
 *  - `play_start`             — a gameplay attempt began.
 *  - `play_complete`          — a gameplay attempt reached the end.
 *  - `repeat_play`            — a repeat play by a returning listener.
 *  - `spotify_link_click`     — the Spotify Listen/Follow link was clicked.
 *  - `soundcloud_link_click`  — the SoundCloud Listen/Follow link was clicked.
 *  - `profile_view`           — an artist profile was viewed.
 *  - `campaign_participation`— a player joined / progressed a campaign goal.
 */
export const AnalyticsEventKind = z.enum([
  "impression",
  "page_view",
  "song_preview",
  "unlock",
  "play_start",
  "play_complete",
  "repeat_play",
  "spotify_link_click",
  "soundcloud_link_click",
  "profile_view",
  "campaign_participation",
]);
export type AnalyticsEventKind = z.infer<typeof AnalyticsEventKind>;

/** All event kinds, in canonical order (mirrors the 0009 CHECK list). */
export const ANALYTICS_EVENT_KINDS: readonly AnalyticsEventKind[] = AnalyticsEventKind.options;

/**
 * THE INGEST SHAPE. What an emitter (a server flow via the `emit()` helper, or a
 * thin client beacon for genuinely client-side actions like a link click) hands
 * the analytics subsystem for ONE occurrence. It carries the kind + the subject
 * ids + optional non-identifying props — NEVER a count, total, or aggregate. The
 * server stamps `occurred_at` and the acting `user_id` (from the auth context);
 * they are intentionally absent here so a client can never forge them.
 */
export const AnalyticsEventInput = z.object({
  kind: AnalyticsEventKind,
  song_id: Uuid.nullable().default(null),
  campaign_id: Uuid.nullable().default(null),
  artist_id: Uuid.nullable().default(null),
  /** Non-identifying context, e.g. `{ surface: "home_featured", difficulty: "hard" }`. */
  props: z.record(z.unknown()).default({}),
});
export type AnalyticsEventInput = z.infer<typeof AnalyticsEventInput>;

/** A stored raw event (mirrors `analytics_events`). Service-role read only. */
export const AnalyticsEvent = z.object({
  id: z.union([z.number().int(), z.string()]),
  event_type: AnalyticsEventKind,
  artist_id: Uuid.nullable(),
  song_id: Uuid.nullable(),
  campaign_id: Uuid.nullable(),
  user_id: Uuid.nullable(),
  props: z.record(z.unknown()).nullable().default(null),
  occurred_at: IsoTimestamp,
});
export type AnalyticsEvent = z.infer<typeof AnalyticsEvent>;

/* ========================================================================== *
 * Metrics (the derived figures surfaced on the dashboard — SPEC §12)
 * ========================================================================== */

/**
 * The derived metrics the dashboard surfaces (SPEC §12). Count metrics fold
 * directly from one event kind; `unique_listeners` is a distinct-user count;
 * `completion_rate` and `average_score` are computed, not summed. These drive the
 * aggregate tiles, the time-series selector, and the aggregate `metric` key.
 */
export const AnalyticsMetricKind = z.enum([
  "impressions",
  "page_views",
  "preview_plays",
  "unique_listeners",
  "unlocks",
  "gameplay_starts",
  "completed_plays",
  "completion_rate", // completed_plays / gameplay_starts (0..1), derived
  "repeat_plays",
  "campaign_participation",
  "spotify_link_clicks",
  "soundcloud_link_clicks",
  "profile_views",
  "average_score", // mean recomputed score over the range, derived
]);
export type AnalyticsMetricKind = z.infer<typeof AnalyticsMetricKind>;

/**
 * The count metric each event kind rolls up into (the aggregation fold). Derived
 * metrics (`completion_rate`, `average_score`, `unique_listeners`) are NOT in this
 * map — they need distinct-user / cross-metric math, not a per-kind sum.
 */
export const EVENT_KIND_TO_METRIC: Readonly<Record<AnalyticsEventKind, AnalyticsMetricKind>> = {
  impression: "impressions",
  page_view: "page_views",
  song_preview: "preview_plays",
  unlock: "unlocks",
  play_start: "gameplay_starts",
  play_complete: "completed_plays",
  repeat_play: "repeat_plays",
  spotify_link_click: "spotify_link_clicks",
  soundcloud_link_click: "soundcloud_link_clicks",
  profile_view: "profile_views",
  campaign_participation: "campaign_participation",
};

/** The analytics scope an aggregate / query is keyed to (mirrors the DB CHECK). */
export const AnalyticsScope = z.enum(["song", "campaign", "artist"]);
export type AnalyticsScope = z.infer<typeof AnalyticsScope>;

/** A stored daily aggregate (mirrors `analytics_aggregates`). */
export const AnalyticsAggregate = z.object({
  scope: AnalyticsScope,
  scope_id: Uuid,
  metric: AnalyticsMetricKind,
  /** The UTC day the value is bucketed into (`YYYY-MM-DD`). */
  period: z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "expected YYYY-MM-DD"),
  value: z.number().int().min(0),
});
export type AnalyticsAggregate = z.infer<typeof AnalyticsAggregate>;

/* ========================================================================== *
 * Pure aggregation fold (server job + client recompute share this — SPEC §17)
 * ========================================================================== */

/**
 * Pure: fold a batch of raw events into per-(metric, UTC-day) counts for one
 * scope. Deterministic and side-effect free so the async aggregation RPC/job and
 * any client recomputation produce identical numbers. Events whose kind has no
 * count metric (none today) or that fall outside the scope are ignored by the
 * caller before this runs. Returns a map keyed `"<metric>\u0000<YYYY-MM-DD>"`.
 */
export function foldEventsToAggregate(
  events: ReadonlyArray<{ event_type: AnalyticsEventKind; occurred_at: string }>,
): Map<string, number> {
  const out = new Map<string, number>();
  for (const e of events) {
    const metric = EVENT_KIND_TO_METRIC[e.event_type];
    if (!metric) continue;
    const day = e.occurred_at.slice(0, 10); // ISO `YYYY-MM-DD` prefix (UTC)
    const key = `${metric}\u0000${day}`;
    out.set(key, (out.get(key) ?? 0) + 1);
  }
  return out;
}

/** Pure: completion rate (0..1), guarding divide-by-zero (SPEC §12). */
export function completionRate(completedPlays: number, gameplayStarts: number): number {
  if (gameplayStarts <= 0) return 0;
  return Math.max(0, Math.min(1, completedPlays / gameplayStarts));
}

/* ========================================================================== *
 * Query / response DTO primitives (date range, time series, breakdowns)
 * ========================================================================== */

/** Date-range granularity for a time series (SPEC §12 time-series charts). */
export const AnalyticsGranularity = z.enum(["day", "week", "month"]);
export type AnalyticsGranularity = z.infer<typeof AnalyticsGranularity>;

/**
 * An inclusive `YYYY-MM-DD` date range (SPEC §12 date-range filtering). The build
 * agent enforces `from <= to` and a max span; this shapes the input.
 */
export const AnalyticsDateRange = z.object({
  from: z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "expected YYYY-MM-DD"),
  to: z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "expected YYYY-MM-DD"),
  granularity: AnalyticsGranularity.default("day"),
});
export type AnalyticsDateRange = z.infer<typeof AnalyticsDateRange>;

/** One point in a metric time series. */
export const AnalyticsTimeSeriesPoint = z.object({
  period: z.string(),
  value: z.number(),
});
export type AnalyticsTimeSeriesPoint = z.infer<typeof AnalyticsTimeSeriesPoint>;

/** A single metric's time series over the queried range. */
export const AnalyticsTimeSeries = z.object({
  metric: AnalyticsMetricKind,
  points: z.array(AnalyticsTimeSeriesPoint).default([]),
});
export type AnalyticsTimeSeries = z.infer<typeof AnalyticsTimeSeries>;

/** The aggregate metric tiles for a scope over a range (counts + derived rates). */
export const AnalyticsSummary = z.object({
  scope: AnalyticsScope,
  scope_id: Uuid,
  range: AnalyticsDateRange,
  /** metric → value (counts are integers; rates are 0..1; average_score a mean). */
  metrics: z.record(AnalyticsMetricKind, z.number()).default({}),
  unique_listeners: z.number().int().min(0).default(0),
});
export type AnalyticsSummary = z.infer<typeof AnalyticsSummary>;

/**
 * Per-SONG breakdown row (SPEC §12 per-song breakdowns): headline counts plus the
 * difficulty distribution of completed plays and a bucketed score distribution.
 */
export const SongAnalyticsBreakdown = z.object({
  song_id: Uuid,
  title: z.string().nullable().default(null),
  gameplay_starts: z.number().int().min(0).default(0),
  completed_plays: z.number().int().min(0).default(0),
  completion_rate: z.number().min(0).max(1).default(0),
  unlocks: z.number().int().min(0).default(0),
  unique_listeners: z.number().int().min(0).default(0),
  average_score: z.number().min(0).default(0),
  /** Completed-play counts by difficulty (SPEC §12 difficulty distribution). */
  difficulty_distribution: z.record(Difficulty, z.number().int().min(0)).default({}),
  /** Ordered buckets of recomputed scores (labels owned by the build agent). */
  score_distribution: z
    .array(z.object({ bucket: z.string(), count: z.number().int().min(0) }))
    .default([]),
});
export type SongAnalyticsBreakdown = z.infer<typeof SongAnalyticsBreakdown>;

/** Per-CAMPAIGN breakdown row (SPEC §12 per-campaign breakdowns). */
export const CampaignAnalyticsBreakdown = z.object({
  campaign_id: Uuid,
  title: z.string().nullable().default(null),
  impressions: z.number().int().min(0).default(0),
  page_views: z.number().int().min(0).default(0),
  unique_listeners: z.number().int().min(0).default(0),
  gameplay_starts: z.number().int().min(0).default(0),
  completed_plays: z.number().int().min(0).default(0),
  completion_rate: z.number().min(0).max(1).default(0),
  unlocks: z.number().int().min(0).default(0),
  participation: z.number().int().min(0).default(0),
  spotify_link_clicks: z.number().int().min(0).default(0),
  soundcloud_link_clicks: z.number().int().min(0).default(0),
  /** Per-song rows within the campaign. */
  songs: z.array(SongAnalyticsBreakdown).default([]),
});
export type CampaignAnalyticsBreakdown = z.infer<typeof CampaignAnalyticsBreakdown>;
