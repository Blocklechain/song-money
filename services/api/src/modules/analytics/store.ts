/**
 * ANALYTICS data access (SPEC §12, §17). Behind the `AnalyticsStore` seam. Raw
 * events are SERVICE-ROLE only (never publicly readable — RLS); aggregates are
 * read owner-scoped by the service. The async aggregation RPC
 * (`aggregate_analytics`) is the SECURITY DEFINER roll-up in 0009 — this store
 * calls it; the per-song/per-campaign BREAKDOWN reads (difficulty + score
 * distributions) are the analytics-api build-agent seams.
 */
import { AppError } from "@songmoney/shared";
import {
  ANALYTICS_EVENT_KINDS,
  EVENT_KIND_TO_METRIC,
  type AnalyticsEventKind,
  type AnalyticsMetricKind,
  type AnalyticsScope,
  type Difficulty,
} from "@songmoney/contracts";
import { db } from "../../db.js";
import { logger } from "../../logger.js";

/** The scope → event column the raw stream is keyed by. */
function scopeColumn(scope: AnalyticsScope): "song_id" | "campaign_id" | "artist_id" {
  return scope === "song" ? "song_id" : scope === "campaign" ? "campaign_id" : "artist_id";
}

/** The event kinds whose fold produces one of the requested metrics (or all). */
function eventKindsForMetrics(metrics: AnalyticsMetricKind[] | null): AnalyticsEventKind[] {
  if (!metrics || metrics.length === 0) return [...ANALYTICS_EVENT_KINDS];
  const want = new Set(metrics);
  return ANALYTICS_EVENT_KINDS.filter((k) => want.has(EVENT_KIND_TO_METRIC[k]));
}

function isMissingRelation(error: { code?: string; message?: string }): boolean {
  if (error?.code === "PGRST202" || error?.code === "42P01") return true;
  const msg = (error?.message ?? "").toLowerCase();
  return msg.includes("does not exist") || msg.includes("could not find");
}

export interface AggregateRow {
  metric: AnalyticsMetricKind;
  period: string; // YYYY-MM-DD
  value: number;
}

/** A song (or campaign) the breakdown enumerates, with its display title. */
export interface ScopeSubject {
  id: string;
  title: string | null;
}

/** A per-subject daily aggregate (the breakdown fold input). */
export interface SubjectAggregateRow {
  subject_id: string;
  metric: AnalyticsMetricKind;
  value: number;
}

/**
 * One ACCEPTED (non-flagged) completed play, reduced to exactly what the
 * distributions need — difficulty + recomputed score. The user is deliberately
 * NOT returned: artist-facing analytics are counts/aggregates only, never other
 * players' identities (SPEC §12 "aggregate for privacy", no PII leakage).
 */
export interface PlayStatRow {
  song_id: string;
  difficulty: Difficulty;
  score: number;
}

export interface AnalyticsStore {
  /** The owning artist id for a scoped subject (for owner-scoped read gating). */
  resolveScopeArtist(scope: AnalyticsScope, scopeId: string): Promise<string | null>;
  /** Stored daily aggregates for a scope/metrics over an inclusive day range. */
  readAggregates(
    scope: AnalyticsScope,
    scopeId: string,
    metrics: AnalyticsMetricKind[] | null,
    from: string,
    to: string,
  ): Promise<AggregateRow[]>;
  /** Distinct acting users for a scope over a range (unique listeners, SPEC §12). */
  uniqueListeners(scope: AnalyticsScope, scopeId: string, from: string, to: string): Promise<number>;
  /** Run the async aggregation roll-up for a UTC day (0009 `aggregate_analytics`). */
  runAggregation(day: string): Promise<{ aggregated: number }>;
  /**
   * On-the-fly per-(metric, UTC-day) counts folded directly from the raw
   * `analytics_events` stream for a scope over a range — the CORRECTNESS fallback
   * used when `analytics_aggregates` has no rows yet (the async roll-up has not
   * run). Byte-identical folding to `aggregate_analytics` / `foldEventsToAggregate`
   * (UTC bucketing). Count metrics only (derived metrics are computed by the service).
   */
  rawCounts(
    scope: AnalyticsScope,
    scopeId: string,
    metrics: AnalyticsMetricKind[] | null,
    from: string,
    to: string,
  ): Promise<AggregateRow[]>;

  /* ---- per-song / per-campaign BREAKDOWN reads (SPEC §12) ----------------- */

  /** The songs a breakdown enumerates for a scope (owned by the resolved artist). */
  scopeSongs(scope: AnalyticsScope, scopeId: string): Promise<ScopeSubject[]>;
  /** The campaigns a breakdown enumerates for a scope (owned by the artist). */
  scopeCampaigns(scope: AnalyticsScope, scopeId: string): Promise<ScopeSubject[]>;
  /** The song ids (ordered) belonging to a campaign's tracklist. */
  campaignSongIds(campaignId: string): Promise<string[]>;
  /** Stored daily aggregates keyed per song over a range (breakdown counts). */
  readSongAggregates(songIds: string[], from: string, to: string): Promise<SubjectAggregateRow[]>;
  /** Stored daily aggregates keyed per campaign over a range (breakdown counts). */
  readCampaignAggregates(campaignIds: string[], from: string, to: string): Promise<SubjectAggregateRow[]>;
  /** Distinct play_start users per song over a range (unique listeners). */
  songUniqueListeners(songIds: string[], from: string, to: string): Promise<Map<string, number>>;
  /** Distinct play_start users per campaign over a range (unique listeners). */
  campaignUniqueListeners(campaignIds: string[], from: string, to: string): Promise<Map<string, number>>;
  /**
   * Accepted (non-flagged) completed plays per song over a range — difficulty +
   * recomputed score only. Feeds the difficulty/score distributions + average
   * score (SPEC §12). Never returns the acting user (no PII).
   */
  songPlayStats(songIds: string[], from: string, to: string): Promise<PlayStatRow[]>;
}

export function supabaseAnalyticsStore(): AnalyticsStore {
  return {
    async resolveScopeArtist(scope, scopeId) {
      if (scope === "artist") return scopeId;
      const table = scope === "song" ? "songs" : "campaigns";
      const { data, error } = await db().from(table).select("artist_id").eq("id", scopeId).maybeSingle();
      if (error) throw AppError.internal(`analytics scope resolve failed: ${error.message}`);
      return (data?.artist_id as string | undefined) ?? null;
    },

    async readAggregates(scope, scopeId, metrics, from, to) {
      let q = db()
        .from("analytics_aggregates")
        .select("metric, period, value")
        .eq("scope", scope)
        .eq("scope_id", scopeId)
        .gte("period", from)
        .lte("period", to);
      if (metrics && metrics.length) q = q.in("metric", metrics);
      const { data, error } = await q;
      if (error) {
        if (isMissingRelation(error)) return [];
        throw AppError.internal(`analytics aggregates read failed: ${error.message}`);
      }
      return (data ?? []).map((r) => ({
        metric: r.metric as AnalyticsMetricKind,
        period: String(r.period).slice(0, 10),
        value: Number(r.value),
      }));
    },

    async uniqueListeners(scope, scopeId, from, to) {
      // Distinct users with a gameplay_start in the range. Counted from the raw
      // stream (service-role) — never surfaced per-user (SPEC §12 privacy).
      const col = scope === "song" ? "song_id" : scope === "campaign" ? "campaign_id" : "artist_id";
      const { data, error } = await db()
        .from("analytics_events")
        .select("user_id")
        .eq("event_type", "play_start")
        .eq(col, scopeId)
        .gte("occurred_at", `${from}T00:00:00.000Z`)
        .lte("occurred_at", `${to}T23:59:59.999Z`)
        .not("user_id", "is", null);
      if (error) {
        if (isMissingRelation(error)) return 0;
        throw AppError.internal(`analytics unique listeners read failed: ${error.message}`);
      }
      return new Set((data ?? []).map((r) => r.user_id as string)).size;
    },

    async runAggregation(day) {
      const { data, error } = await db().rpc("aggregate_analytics", { p_day: day });
      if (error) {
        if (isMissingRelation(error)) {
          logger().warn("analytics.runAggregation: aggregate_analytics RPC (0009) not applied yet");
          return { aggregated: 0 };
        }
        throw AppError.internal(`analytics aggregation failed: ${error.message}`);
      }
      const row = (data ?? {}) as { aggregated?: number };
      return { aggregated: Number(row.aggregated ?? 0) };
    },

    async rawCounts(scope, scopeId, metrics, from, to) {
      const kinds = eventKindsForMetrics(metrics);
      if (kinds.length === 0) return [];
      const { data, error } = await db()
        .from("analytics_events")
        .select("event_type, occurred_at")
        .eq(scopeColumn(scope), scopeId)
        .in("event_type", kinds)
        .gte("occurred_at", `${from}T00:00:00.000Z`)
        .lte("occurred_at", `${to}T23:59:59.999Z`);
      if (error) {
        if (isMissingRelation(error)) return [];
        throw AppError.internal(`analytics raw counts read failed: ${error.message}`);
      }
      // Fold per (metric, UTC day) — identical bucketing to foldEventsToAggregate.
      const counts = new Map<string, number>();
      for (const r of data ?? []) {
        const metric = EVENT_KIND_TO_METRIC[r.event_type as AnalyticsEventKind];
        if (!metric) continue;
        const day = String(r.occurred_at).slice(0, 10);
        const key = `${metric}\u0000${day}`;
        counts.set(key, (counts.get(key) ?? 0) + 1);
      }
      const out: AggregateRow[] = [];
      for (const [key, value] of counts) {
        const [metric, period] = key.split("\u0000");
        out.push({ metric: metric as AnalyticsMetricKind, period: period!, value });
      }
      return out;
    },

    async scopeSongs(scope, scopeId) {
      if (scope === "song") {
        const { data, error } = await db().from("songs").select("id, title").eq("id", scopeId).maybeSingle();
        if (error) {
          if (isMissingRelation(error)) return [];
          throw AppError.internal(`analytics song read failed: ${error.message}`);
        }
        return data ? [{ id: data.id as string, title: (data.title as string | null) ?? null }] : [];
      }
      if (scope === "artist") {
        const { data, error } = await db()
          .from("songs")
          .select("id, title")
          .eq("artist_id", scopeId)
          .order("created_at", { ascending: false });
        if (error) {
          if (isMissingRelation(error)) return [];
          throw AppError.internal(`analytics artist songs read failed: ${error.message}`);
        }
        return (data ?? []).map((r) => ({ id: r.id as string, title: (r.title as string | null) ?? null }));
      }
      // scope === "campaign": the campaign's ordered tracklist, joined to titles.
      const ids = await this.campaignSongIds(scopeId);
      if (ids.length === 0) return [];
      const { data, error } = await db().from("songs").select("id, title").in("id", ids);
      if (error) {
        if (isMissingRelation(error)) return [];
        throw AppError.internal(`analytics campaign songs read failed: ${error.message}`);
      }
      const byId = new Map((data ?? []).map((r) => [r.id as string, (r.title as string | null) ?? null]));
      // Preserve tracklist order.
      return ids.filter((id) => byId.has(id)).map((id) => ({ id, title: byId.get(id) ?? null }));
    },

    async scopeCampaigns(scope, scopeId) {
      if (scope === "campaign") {
        const { data, error } = await db()
          .from("campaigns")
          .select("id, title")
          .eq("id", scopeId)
          .maybeSingle();
        if (error) {
          if (isMissingRelation(error)) return [];
          throw AppError.internal(`analytics campaign read failed: ${error.message}`);
        }
        return data ? [{ id: data.id as string, title: (data.title as string | null) ?? null }] : [];
      }
      // Per-campaign breakdowns enumerate an ARTIST's campaigns (SPEC §12).
      const { data, error } = await db()
        .from("campaigns")
        .select("id, title")
        .eq("artist_id", scopeId)
        .order("created_at", { ascending: false });
      if (error) {
        if (isMissingRelation(error)) return [];
        throw AppError.internal(`analytics artist campaigns read failed: ${error.message}`);
      }
      return (data ?? []).map((r) => ({ id: r.id as string, title: (r.title as string | null) ?? null }));
    },

    async campaignSongIds(campaignId) {
      const { data, error } = await db()
        .from("campaign_songs")
        .select("song_id, position")
        .eq("campaign_id", campaignId)
        .order("position", { ascending: true });
      if (error) {
        if (isMissingRelation(error)) return [];
        throw AppError.internal(`analytics campaign tracklist read failed: ${error.message}`);
      }
      return (data ?? []).map((r) => r.song_id as string);
    },

    async readSongAggregates(songIds, from, to) {
      if (songIds.length === 0) return [];
      const { data, error } = await db()
        .from("analytics_aggregates")
        .select("scope_id, metric, value")
        .eq("scope", "song")
        .in("scope_id", songIds)
        .gte("period", from)
        .lte("period", to);
      if (error) {
        if (isMissingRelation(error)) return [];
        throw AppError.internal(`analytics song aggregates read failed: ${error.message}`);
      }
      return (data ?? []).map((r) => ({
        subject_id: r.scope_id as string,
        metric: r.metric as AnalyticsMetricKind,
        value: Number(r.value),
      }));
    },

    async readCampaignAggregates(campaignIds, from, to) {
      if (campaignIds.length === 0) return [];
      const { data, error } = await db()
        .from("analytics_aggregates")
        .select("scope_id, metric, value")
        .eq("scope", "campaign")
        .in("scope_id", campaignIds)
        .gte("period", from)
        .lte("period", to);
      if (error) {
        if (isMissingRelation(error)) return [];
        throw AppError.internal(`analytics campaign aggregates read failed: ${error.message}`);
      }
      return (data ?? []).map((r) => ({
        subject_id: r.scope_id as string,
        metric: r.metric as AnalyticsMetricKind,
        value: Number(r.value),
      }));
    },

    async songUniqueListeners(songIds, from, to) {
      return uniqueListenersBy("song_id", songIds, from, to);
    },

    async campaignUniqueListeners(campaignIds, from, to) {
      return uniqueListenersBy("campaign_id", campaignIds, from, to);
    },

    async songPlayStats(songIds, from, to) {
      if (songIds.length === 0) return [];
      // Accepted completed plays: a non-flagged score_submission joined to its
      // session for the played difficulty. The recompute is authoritative (SPEC
      // §16); flagged plays never enter artist analytics. No user id selected.
      const { data, error } = await db()
        .from("score_submissions")
        .select("song_id, score, gameplay_sessions!inner(difficulty)")
        .in("song_id", songIds)
        .eq("flagged", false)
        .gte("created_at", `${from}T00:00:00.000Z`)
        .lte("created_at", `${to}T23:59:59.999Z`);
      if (error) {
        if (isMissingRelation(error)) return [];
        throw AppError.internal(`analytics play stats read failed: ${error.message}`);
      }
      return (data ?? []).map((r) => {
        const session = Array.isArray(r.gameplay_sessions) ? r.gameplay_sessions[0] : r.gameplay_sessions;
        return {
          song_id: r.song_id as string,
          difficulty: (session?.difficulty as Difficulty) ?? "easy",
          score: Number(r.score),
        };
      });
    },
  };
}

/**
 * Distinct `play_start` users per subject over a range, counted from the raw
 * service-role stream and surfaced only as a per-subject COUNT (never per-user —
 * SPEC §12 privacy). Shared by the song + campaign unique-listener reads.
 */
async function uniqueListenersBy(
  column: "song_id" | "campaign_id",
  ids: string[],
  from: string,
  to: string,
): Promise<Map<string, number>> {
  const out = new Map<string, number>();
  if (ids.length === 0) return out;
  const { data, error } = await db()
    .from("analytics_events")
    .select(`${column}, user_id`)
    .eq("event_type", "play_start")
    .in(column, ids)
    .gte("occurred_at", `${from}T00:00:00.000Z`)
    .lte("occurred_at", `${to}T23:59:59.999Z`)
    .not("user_id", "is", null);
  if (error) {
    if (isMissingRelation(error)) return out;
    throw AppError.internal(`analytics unique listeners read failed: ${error.message}`);
  }
  const seen = new Map<string, Set<string>>();
  for (const r of data ?? []) {
    const subject = (r as Record<string, unknown>)[column] as string | null;
    const user = r.user_id as string | null;
    if (!subject || !user) continue;
    let set = seen.get(subject);
    if (!set) seen.set(subject, (set = new Set<string>()));
    set.add(user);
  }
  for (const [subject, set] of seen) out.set(subject, set.size);
  return out;
}
