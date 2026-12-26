/**
 * ANALYTICS orchestration (SPEC §12). The ingest (one server-recorded fact), the
 * owner-scoped summary + time series computed from the stored aggregates, and the
 * per-song / per-campaign breakdown seams. Every count/rate is computed
 * server-side; nothing accepts a client total.
 */
import { AppError } from "@songmoney/shared";
import {
  completionRate,
  SongAnalyticsBreakdown,
  CampaignAnalyticsBreakdown,
  type AnalyticsEventInput,
  type AnalyticsMetricKind,
  type AnalyticsQuery,
  type AnalyticsSummaryResponse,
  type AnalyticsTimeSeriesQuery,
  type AnalyticsTimeSeriesResponse,
  type CampaignAnalyticsBreakdownResponse,
  type RecordAnalyticsEventRequest,
  type RecordAnalyticsEventResponse,
  type SongAnalyticsBreakdownResponse,
  type AnalyticsScope,
} from "@songmoney/contracts";
import {
  bucketPeriod,
  dedupeEvents,
  difficultyDistribution,
  enumerateDays,
  meanScore,
  scoreDistribution,
  summarizeAggregates,
} from "./rules.js";
import { emitAnalyticsEvent, emitAnalyticsEvents } from "./emit.js";
import {
  supabaseAnalyticsStore,
  type AnalyticsStore,
  type PlayStatRow,
  type ScopeSubject,
  type SubjectAggregateRow,
} from "./store.js";

/**
 * Record one analytics occurrence from an authenticated beacon (client-originated
 * actions only — a link click, a preview). Most events are emitted server-side by
 * `emitAnalyticsEvent` from the owning flow; this is the thin HTTP front door for
 * the genuinely client-side ones. Server stamps the time + user.
 */
export async function recordEvent(
  input: RecordAnalyticsEventRequest,
  actingUserId: string | null,
  now: Date = new Date(),
): Promise<RecordAnalyticsEventResponse> {
  const recorded = await emitAnalyticsEvent(input, actingUserId);
  return { recorded, occurred_at: now.toISOString() };
}

/** The ack for a batched ingest: how many unique facts were recorded + dropped. */
export interface RecordAnalyticsEventsResult {
  recorded: number;
  deduped: number;
  occurred_at: string;
}

/**
 * Record a BATCH of occurrences in one insert (SPEC §20 batch analytics). The
 * batch is first de-duplicated so an identical event repeated in the burst (a
 * retried beacon, a double-fired impression) is counted once — the server never
 * trusts a client to pre-aggregate, so collapsing identical facts is the only
 * safe way to keep counts honest. Fire-and-forget like the single ingest.
 */
export async function recordEvents(
  inputs: ReadonlyArray<AnalyticsEventInput>,
  actingUserId: string | null,
  now: Date = new Date(),
): Promise<RecordAnalyticsEventsResult> {
  const unique = dedupeEvents(inputs);
  const recorded = unique.length === 0 ? 0 : await emitAnalyticsEvents(unique, actingUserId);
  return {
    recorded,
    deduped: inputs.length - unique.length,
    occurred_at: now.toISOString(),
  };
}

/**
 * Assert the caller's artist profile owns the queried scope (SPEC §12 owner-scoped
 * analytics). Raises forbidden/not-found so an artist can only read their own data.
 */
async function assertScopeOwned(
  store: AnalyticsStore,
  scope: AnalyticsScope,
  scopeId: string,
  viewerArtistId: string,
): Promise<void> {
  const owner = await store.resolveScopeArtist(scope, scopeId);
  if (owner === null) throw AppError.notFound("Analytics subject not found");
  if (owner !== viewerArtistId) throw AppError.forbidden("Not your analytics");
}

/** GET summary tiles for a scope over a range (owner-scoped). */
export async function getSummary(
  query: AnalyticsQuery,
  viewerArtistId: string,
  now: Date = new Date(),
  store: AnalyticsStore = supabaseAnalyticsStore(),
): Promise<AnalyticsSummaryResponse> {
  await assertScopeOwned(store, query.scope, query.scope_id, viewerArtistId);
  let rows = await store.readAggregates(query.scope, query.scope_id, null, query.range.from, query.range.to);
  // CORRECTNESS fallback (SPEC §12): when the async roll-up has not run for this
  // range yet, the stored aggregates are empty — compute the counts on the fly
  // from the raw event stream so headline numbers are never silently zero.
  if (rows.length === 0) {
    rows = await store.rawCounts(query.scope, query.scope_id, null, query.range.from, query.range.to);
  }
  const metrics = summarizeAggregates(rows);
  const unique = await store.uniqueListeners(query.scope, query.scope_id, query.range.from, query.range.to);
  return {
    summary: {
      scope: query.scope,
      scope_id: query.scope_id,
      range: query.range,
      metrics,
      unique_listeners: unique,
    },
    server_time: now.toISOString(),
  };
}

/** GET metric time series for a scope over a range (owner-scoped). */
export async function getTimeSeries(
  query: AnalyticsTimeSeriesQuery,
  viewerArtistId: string,
  now: Date = new Date(),
  store: AnalyticsStore = supabaseAnalyticsStore(),
): Promise<AnalyticsTimeSeriesResponse> {
  await assertScopeOwned(store, query.scope, query.scope_id, viewerArtistId);
  let rows = await store.readAggregates(
    query.scope,
    query.scope_id,
    query.metrics,
    query.range.from,
    query.range.to,
  );
  // CORRECTNESS fallback (SPEC §12): empty stored aggregates → fold from the raw
  // event stream so a series is never falsely flat before the roll-up runs.
  if (rows.length === 0) {
    rows = await store.rawCounts(query.scope, query.scope_id, query.metrics, query.range.from, query.range.to);
  }
  const days = enumerateDays(query.range.from, query.range.to);
  // Pre-seed every (metric, bucket) with 0 so the series has no gaps (SPEC §12 charts).
  const series = query.metrics.map((metric) => {
    const buckets = new Map<string, number>();
    for (const day of days) buckets.set(bucketPeriod(day, query.range.granularity), 0);
    for (const r of rows) {
      if (r.metric !== metric) continue;
      const key = bucketPeriod(r.period, query.range.granularity);
      buckets.set(key, (buckets.get(key) ?? 0) + r.value);
    }
    return {
      metric,
      points: [...buckets.entries()]
        .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
        .map(([period, value]) => ({ period, value })),
    };
  });
  return {
    scope: query.scope,
    scope_id: query.scope_id,
    range: query.range,
    series,
    server_time: now.toISOString(),
  };
}

/** Fold per-subject daily aggregate rows into `subject_id → metric → total`. */
function foldSubjectMetrics(
  rows: ReadonlyArray<SubjectAggregateRow>,
): Map<string, Partial<Record<AnalyticsMetricKind, number>>> {
  const out = new Map<string, Partial<Record<AnalyticsMetricKind, number>>>();
  for (const r of rows) {
    let m = out.get(r.subject_id);
    if (!m) out.set(r.subject_id, (m = {}));
    m[r.metric] = (m[r.metric] ?? 0) + r.value;
  }
  return out;
}

/**
 * Build the per-song breakdown rows for a set of songs over a range. Headline
 * counts (gameplay_starts, completed_plays, unlocks) + completion_rate come from
 * the stored `analytics_aggregates` so they reconcile with the summary tiles;
 * difficulty_distribution, score_distribution and average_score come from the
 * ACCEPTED score-submission stream (SPEC §16 authoritative recompute); unique
 * listeners is a distinct-user COUNT from the raw play_start stream. Output is
 * counts/aggregates only — no per-user rows ever (SPEC §12 privacy).
 */
async function buildSongBreakdowns(
  songs: ReadonlyArray<ScopeSubject>,
  from: string,
  to: string,
  store: AnalyticsStore,
): Promise<SongAnalyticsBreakdown[]> {
  if (songs.length === 0) return [];
  const songIds = songs.map((s) => s.id);
  const [aggRows, uniqueMap, playStats] = await Promise.all([
    store.readSongAggregates(songIds, from, to),
    store.songUniqueListeners(songIds, from, to),
    store.songPlayStats(songIds, from, to),
  ]);
  const byMetric = foldSubjectMetrics(aggRows);
  const playsBySong = new Map<string, PlayStatRow[]>();
  for (const p of playStats) {
    let arr = playsBySong.get(p.song_id);
    if (!arr) playsBySong.set(p.song_id, (arr = []));
    arr.push(p);
  }

  return songs.map((song) => {
    const m = byMetric.get(song.id) ?? {};
    const plays = playsBySong.get(song.id) ?? [];
    const scores = plays.map((p) => p.score);
    const gameplayStarts = m.gameplay_starts ?? 0;
    const completedPlays = m.completed_plays ?? 0;
    return SongAnalyticsBreakdown.parse({
      song_id: song.id,
      title: song.title,
      gameplay_starts: gameplayStarts,
      completed_plays: completedPlays,
      completion_rate: completionRate(completedPlays, gameplayStarts),
      unlocks: m.unlocks ?? 0,
      unique_listeners: uniqueMap.get(song.id) ?? 0,
      average_score: meanScore(scores),
      difficulty_distribution: difficultyDistribution(plays.map((p) => p.difficulty)),
      score_distribution: scoreDistribution(scores),
    });
  });
}

/**
 * GET per-song breakdown (SPEC §12): the songs in scope (one song, every song an
 * artist owns, or a campaign's tracklist), each with headline counts, completion
 * rate, difficulty distribution, score distribution and average score — over a
 * date range. Owner-scoped: the caller only ever reads their own analytics.
 */
export async function getSongBreakdown(
  artistId: string,
  query: AnalyticsQuery,
  now: Date = new Date(),
  store: AnalyticsStore = supabaseAnalyticsStore(),
): Promise<SongAnalyticsBreakdownResponse> {
  await assertScopeOwned(store, query.scope, query.scope_id, artistId);
  const songs = await store.scopeSongs(query.scope, query.scope_id);
  const rows = await buildSongBreakdowns(songs, query.range.from, query.range.to, store);
  return { range: query.range, songs: rows, server_time: now.toISOString() };
}

/**
 * GET per-campaign breakdown (SPEC §12): an artist's campaigns (or one campaign),
 * each with campaign-level counts + the nested per-song breakdown of its
 * tracklist, over a date range. Owner-scoped like the song breakdown.
 */
export async function getCampaignBreakdown(
  artistId: string,
  query: AnalyticsQuery,
  now: Date = new Date(),
  store: AnalyticsStore = supabaseAnalyticsStore(),
): Promise<CampaignAnalyticsBreakdownResponse> {
  await assertScopeOwned(store, query.scope, query.scope_id, artistId);
  const { from, to } = query.range;
  const campaigns = await store.scopeCampaigns(query.scope, query.scope_id);
  if (campaigns.length === 0) {
    return { range: query.range, campaigns: [], server_time: now.toISOString() };
  }
  const campaignIds = campaigns.map((c) => c.id);
  const [aggRows, uniqueMap] = await Promise.all([
    store.readCampaignAggregates(campaignIds, from, to),
    store.campaignUniqueListeners(campaignIds, from, to),
  ]);
  const byMetric = foldSubjectMetrics(aggRows);

  const rows = await Promise.all(
    campaigns.map(async (campaign) => {
      const m = byMetric.get(campaign.id) ?? {};
      const songs = await store.scopeSongs("campaign", campaign.id);
      const songRows = await buildSongBreakdowns(songs, from, to, store);
      const gameplayStarts = m.gameplay_starts ?? 0;
      const completedPlays = m.completed_plays ?? 0;
      return CampaignAnalyticsBreakdown.parse({
        campaign_id: campaign.id,
        title: campaign.title,
        impressions: m.impressions ?? 0,
        page_views: m.page_views ?? 0,
        unique_listeners: uniqueMap.get(campaign.id) ?? 0,
        gameplay_starts: gameplayStarts,
        completed_plays: completedPlays,
        completion_rate: completionRate(completedPlays, gameplayStarts),
        unlocks: m.unlocks ?? 0,
        participation: m.campaign_participation ?? 0,
        spotify_link_clicks: m.spotify_link_clicks ?? 0,
        soundcloud_link_clicks: m.soundcloud_link_clicks ?? 0,
        songs: songRows,
      });
    }),
  );
  return { range: query.range, campaigns: rows, server_time: now.toISOString() };
}

/**
 * Run the async aggregation roll-up for a day (SPEC §20 batch/aggregate async).
 * Invoked by a lightweight scheduled trigger; reads fall back to on-the-fly when
 * aggregates are absent, so this is an optimization, not a correctness dependency.
 */
export async function aggregateDay(
  day: string,
  store: AnalyticsStore = supabaseAnalyticsStore(),
): Promise<{ aggregated: number }> {
  return store.runAggregation(day);
}
