/**
 * ARTIST ANALYTICS endpoint DTOs (SPEC §12, Phase 6). The dashboard read surface:
 * a scoped summary (metric tiles), metric time series, and per-song / per-campaign
 * breakdowns — all over a date range — plus the ingest acknowledgement.
 *
 * SERVER IS THE SOLE AUTHORITY. The only WRITE here is a single-occurrence ingest
 * that carries a kind + subject ids + non-identifying props — NEVER a total. The
 * server stamps the time + acting user and computes every count/rate/average from
 * the raw event stream (SPEC §12). There is no endpoint that accepts an aggregate
 * from a client. Reads are owner-scoped (an artist sees only their own songs,
 * campaigns, and profile analytics) and privacy-aggregated.
 *
 * Additive: composes the domain models in `../analytics.js` plus `Uuid`,
 * `IsoTimestamp`. Redefines nothing.
 */
import { z } from "zod";
import { IsoTimestamp, Uuid } from "../common.js";
import {
  AnalyticsDateRange,
  AnalyticsEventInput,
  AnalyticsMetricKind,
  AnalyticsScope,
  AnalyticsSummary,
  AnalyticsTimeSeries,
  CampaignAnalyticsBreakdown,
  SongAnalyticsBreakdown,
} from "../analytics.js";

/* ========================================================================== *
 * Ingest (the one write — a single server-recorded fact)
 * ========================================================================== */

/**
 * Record ONE analytics occurrence. For genuinely client-originated actions (a
 * link click, a preview play) a thin authenticated beacon posts this; most events
 * are emitted server-side by the `emit()` helper from the owning flow. Either way
 * the server stamps `occurred_at` + the acting `user_id`; the body never carries a
 * count. Re-exports the domain ingest shape as the request body.
 */
export const RecordAnalyticsEventRequest = AnalyticsEventInput;
export type RecordAnalyticsEventRequest = z.infer<typeof RecordAnalyticsEventRequest>;

/** Ack for a recorded event — just confirmation, no totals returned to a client. */
export const RecordAnalyticsEventResponse = z.object({
  recorded: z.boolean(),
  occurred_at: IsoTimestamp,
});
export type RecordAnalyticsEventResponse = z.infer<typeof RecordAnalyticsEventResponse>;

/* ========================================================================== *
 * Queries
 * ========================================================================== */

/** Query one scope's analytics over a date range (owner-scoped read). */
export const AnalyticsQuery = z.object({
  scope: AnalyticsScope,
  scope_id: Uuid,
  range: AnalyticsDateRange,
});
export type AnalyticsQuery = z.infer<typeof AnalyticsQuery>;

/** A time-series query: one or more metrics for a scope over a range. */
export const AnalyticsTimeSeriesQuery = z.object({
  scope: AnalyticsScope,
  scope_id: Uuid,
  range: AnalyticsDateRange,
  metrics: z.array(AnalyticsMetricKind).min(1).max(14),
});
export type AnalyticsTimeSeriesQuery = z.infer<typeof AnalyticsTimeSeriesQuery>;

/* ========================================================================== *
 * Responses
 * ========================================================================== */

/** The aggregate metric tiles for a scope over a range. */
export const AnalyticsSummaryResponse = z.object({
  summary: AnalyticsSummary,
  server_time: IsoTimestamp,
});
export type AnalyticsSummaryResponse = z.infer<typeof AnalyticsSummaryResponse>;

/** Metric time series for a scope over a range (SPEC §12 time-series charts). */
export const AnalyticsTimeSeriesResponse = z.object({
  scope: AnalyticsScope,
  scope_id: Uuid,
  range: AnalyticsDateRange,
  series: z.array(AnalyticsTimeSeries).default([]),
  server_time: IsoTimestamp,
});
export type AnalyticsTimeSeriesResponse = z.infer<typeof AnalyticsTimeSeriesResponse>;

/** Per-song breakdown for a scope (an artist's whole catalog, or one campaign). */
export const SongAnalyticsBreakdownResponse = z.object({
  range: AnalyticsDateRange,
  songs: z.array(SongAnalyticsBreakdown).default([]),
  server_time: IsoTimestamp,
});
export type SongAnalyticsBreakdownResponse = z.infer<typeof SongAnalyticsBreakdownResponse>;

/** Per-campaign breakdown for an artist over a range. */
export const CampaignAnalyticsBreakdownResponse = z.object({
  range: AnalyticsDateRange,
  campaigns: z.array(CampaignAnalyticsBreakdown).default([]),
  server_time: IsoTimestamp,
});
export type CampaignAnalyticsBreakdownResponse = z.infer<typeof CampaignAnalyticsBreakdownResponse>;
