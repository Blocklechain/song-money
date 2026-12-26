"use client";

/**
 * Artist analytics dashboard (SPEC §12). A professional read-only console that
 * proves promotional value from SERVER-RECORDED aggregates only — it never
 * computes, sums, or fabricates a figure (SPEC §16/§24). It reads the analytics
 * API through the shared bearer-bound client (`useApi`) and validates every
 * response against the canonical contract DTOs, so a backend drift surfaces as a
 * thrown error, not a wrong screen.
 *
 * Layout: scope + date-range filters → aggregate metric tiles → time-series
 * small multiples (with a table view + CSV export) → per-song and per-campaign
 * breakdowns. Each panel owns its own loading / empty / error state.
 */
import { useCallback, useEffect, useMemo, useState } from "react";
import {
  AnalyticsSummaryResponse,
  AnalyticsTimeSeriesResponse,
  ArtistProfileResponse,
  CampaignAnalyticsBreakdownResponse,
  CampaignListResponse,
  SongAnalyticsBreakdownResponse,
  type AnalyticsMetricKind,
} from "@songmoney/contracts";
import { useApi } from "@/lib/session";
import { Button } from "@/components/ui";
import { DEFAULT_TIMESERIES_METRICS } from "./metrics";
import { summaryToCsv, downloadCsv } from "./csv";
import type { DateRange } from "./dateRange";
import { VizStyles } from "./components/VizStyles";
import { DateRangeControl, defaultRange } from "./components/DateRangeControl";
import { ScopeSelect, type ScopeOption } from "./components/ScopeSelect";
import { MetricTiles } from "./components/MetricTiles";
import { TimeSeriesPanel } from "./components/TimeSeriesPanel";
import { SongBreakdownTable, CampaignBreakdownTable } from "./components/BreakdownTables";

interface Async<T> {
  data: T | null;
  loading: boolean;
  error: unknown;
}

const IDLE = { data: null, loading: true, error: null } as const;

function rangeQuery(scope: ScopeOption, range: DateRange) {
  return { scope: scope.scope, scope_id: scope.scopeId, from: range.from, to: range.to, granularity: range.granularity };
}

export function AnalyticsDashboard() {
  const api = useApi();
  const [today] = useState(() => new Date());
  const [range, setRange] = useState<DateRange>(() => defaultRange("30d", today));
  const [metrics, setMetrics] = useState<AnalyticsMetricKind[]>([...DEFAULT_TIMESERIES_METRICS]);

  // Scopes (artist catalog + campaigns) ------------------------------------
  const [scopeState, setScopeState] = useState<Async<{ options: ScopeOption[]; artistId: string }>>(IDLE);
  const [scopeKey, setScopeKey] = useState<string>("");

  useEffect(() => {
    let cancelled = false;
    setScopeState((s) => ({ ...s, loading: true, error: null }));
    (async () => {
      const profile = await api.request("/artist/profile", { schema: ArtistProfileResponse });
      const artistId = profile.profile.artist_id;
      const options: ScopeOption[] = [{ key: `artist:${artistId}`, label: "Whole catalog", scope: "artist", scopeId: artistId }];
      try {
        const campaigns = await api.request("/campaigns/mine", { schema: CampaignListResponse, query: { limit: 100 } });
        for (const c of campaigns.items) {
          options.push({ key: `campaign:${c.id}`, label: `Campaign — ${c.title}`, scope: "campaign", scopeId: c.id });
        }
      } catch {
        // Campaigns are optional for the scope picker; the catalog scope still works.
      }
      if (cancelled) return;
      setScopeState({ data: { options, artistId }, loading: false, error: null });
      setScopeKey((prev) => prev || options[0]?.key || "");
    })().catch((error) => {
      if (!cancelled) setScopeState({ data: null, loading: false, error });
    });
    return () => {
      cancelled = true;
    };
  }, [api]);

  const activeScope = useMemo<ScopeOption | null>(() => {
    const opts = scopeState.data?.options ?? [];
    return opts.find((o) => o.key === scopeKey) ?? opts[0] ?? null;
  }, [scopeState.data, scopeKey]);

  const artistId = scopeState.data?.artistId ?? null;

  // Summary + time series (follow the selected scope) ----------------------
  const [summary, setSummary] = useState<Async<AnalyticsSummaryResponse>>(IDLE);
  const [series, setSeries] = useState<Async<AnalyticsTimeSeriesResponse>>(IDLE);
  const [reloadKey, setReloadKey] = useState(0);
  const retryScoped = useCallback(() => setReloadKey((k) => k + 1), []);

  const metricsParam = metrics.join(",");

  useEffect(() => {
    if (!activeScope) return;
    let cancelled = false;
    const q = rangeQuery(activeScope, range);

    setSummary((s) => ({ ...s, loading: true, error: null }));
    api
      .request("/analytics/summary", { schema: AnalyticsSummaryResponse, query: q })
      .then((data) => !cancelled && setSummary({ data, loading: false, error: null }))
      .catch((error) => !cancelled && setSummary({ data: null, loading: false, error }));

    if (metrics.length === 0) {
      setSeries({ data: null, loading: false, error: null });
    } else {
      setSeries((s) => ({ ...s, loading: true, error: null }));
      api
        .request("/analytics/timeseries", { schema: AnalyticsTimeSeriesResponse, query: { ...q, metrics: metricsParam } })
        .then((data) => !cancelled && setSeries({ data, loading: false, error: null }))
        .catch((error) => !cancelled && setSeries({ data: null, loading: false, error }));
    }
    return () => {
      cancelled = true;
    };
  }, [api, activeScope, range, metricsParam, metrics.length, reloadKey]);

  // Breakdowns (always catalog-wide) ---------------------------------------
  const [songs, setSongs] = useState<Async<SongAnalyticsBreakdownResponse>>(IDLE);
  const [campaignRows, setCampaignRows] = useState<Async<CampaignAnalyticsBreakdownResponse>>(IDLE);
  const [bdKey, setBdKey] = useState(0);
  const retryBreakdowns = useCallback(() => setBdKey((k) => k + 1), []);

  useEffect(() => {
    if (!artistId) return;
    let cancelled = false;
    const q = { scope: "artist" as const, scope_id: artistId, from: range.from, to: range.to, granularity: range.granularity };

    setSongs((s) => ({ ...s, loading: true, error: null }));
    api
      .request("/analytics/songs", { schema: SongAnalyticsBreakdownResponse, query: q })
      .then((data) => !cancelled && setSongs({ data, loading: false, error: null }))
      .catch((error) => !cancelled && setSongs({ data: null, loading: false, error }));

    setCampaignRows((s) => ({ ...s, loading: true, error: null }));
    api
      .request("/analytics/campaigns", { schema: CampaignAnalyticsBreakdownResponse, query: q })
      .then((data) => !cancelled && setCampaignRows({ data, loading: false, error: null }))
      .catch((error) => !cancelled && setCampaignRows({ data: null, loading: false, error }));

    return () => {
      cancelled = true;
    };
  }, [api, artistId, range, bdKey]);

  const toggleMetric = useCallback((metric: AnalyticsMetricKind) => {
    setMetrics((prev) => (prev.includes(metric) ? prev.filter((m) => m !== metric) : [...prev, metric]));
  }, []);

  const csvName = useMemo(() => `analytics-${activeScope?.scope ?? "catalog"}-${range.from}_${range.to}`, [activeScope, range]);

  return (
    <div className="sm-viz">
      <VizStyles />

      <header className="dash__head" style={{ marginBottom: 18 }}>
        <p className="eyebrow">Artist Portal</p>
        <h1 className="dash__title">Analytics</h1>
        <p className="lede">
          Server-recorded engagement for your catalog and campaigns. Every number here is computed by the
          server over the range you pick — outbound link clicks are on-platform clicks, never claimed streams,
          follows, or purchases.
        </p>
      </header>

      <div className="sm-viz__filters">
        <ScopeSelect
          options={scopeState.data?.options ?? []}
          value={scopeKey}
          loading={scopeState.loading}
          onChange={setScopeKey}
        />
        <div style={{ flex: "1 1 240px" }}>
          <DateRangeControl range={range} onChange={setRange} today={today} />
        </div>
        <div className="sm-viz__spacer" />
        <Button
          variant="subtle"
          size="sm"
          disabled={!summary.data}
          onClick={() => summary.data && downloadCsv(`${csvName}-summary.csv`, summaryToCsv(summary.data))}
        >
          Export summary CSV
        </Button>
      </div>

      {scopeState.error ? (
        <MetricTiles summary={null} loading={false} error={scopeState.error} onRetry={() => setScopeKey("")} />
      ) : (
        <>
          <section aria-label="Aggregate metrics">
            <MetricTiles summary={summary.data} loading={summary.loading} error={summary.error} onRetry={retryScoped} />
          </section>

          <section className="sm-section" aria-label="Engagement over time">
            <TimeSeriesPanel
              timeseries={series.data}
              selected={metrics}
              onToggleMetric={toggleMetric}
              loading={series.loading}
              error={series.error}
              onRetry={retryScoped}
              csvName={csvName}
            />
          </section>

          <section className="sm-section" aria-label="Per-song breakdown">
            <SongBreakdownTable data={songs.data} loading={songs.loading} error={songs.error} onRetry={retryBreakdowns} />
          </section>

          <section className="sm-section" aria-label="Per-campaign breakdown">
            <CampaignBreakdownTable data={campaignRows.data} loading={campaignRows.loading} error={campaignRows.error} onRetry={retryBreakdowns} />
          </section>
        </>
      )}
    </div>
  );
}
