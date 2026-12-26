"use client";

/**
 * Time-series panel (SPEC §12 time-series charts). Shows the selected metrics as
 * SMALL MULTIPLES — one single-series facet per metric, each with its own y-axis
 * and one hue. This deliberately avoids plotting metrics of different scale on a
 * shared axis (the dataviz "one axis, never dual-axis" rule); identity is carried
 * by each facet's title, not by color.
 *
 * A chart/table toggle gives the accessible table view, and CSV export serialises
 * the exact server points. Only COUNT metrics are offered — derived metrics
 * (completion rate, unique listeners) are not stored as daily rows, so charting
 * them would draw dishonest zeros.
 */
import { useMemo, useState } from "react";
import type { AnalyticsMetricKind, AnalyticsTimeSeriesResponse } from "@songmoney/contracts";
import { Button, Card, CardBody, CardHeader, DataTable, type Column } from "@/components/ui";
import { COUNT_METRICS, formatFull, METRIC_META } from "../metrics";
import { timeSeriesToCsv, downloadCsv } from "../csv";
import { LineChart } from "./LineChart";
import { ErrorState, Skeleton } from "./States";

type View = "chart" | "table";

interface PeriodRow {
  period: string;
  values: Partial<Record<AnalyticsMetricKind, number>>;
}

export function TimeSeriesPanel({
  timeseries,
  selected,
  onToggleMetric,
  loading,
  error,
  onRetry,
  csvName,
}: {
  timeseries: AnalyticsTimeSeriesResponse | null;
  selected: AnalyticsMetricKind[];
  onToggleMetric: (metric: AnalyticsMetricKind) => void;
  loading: boolean;
  error: unknown;
  onRetry?: () => void;
  csvName: string;
}) {
  const [view, setView] = useState<View>("chart");

  const tableRows = useMemo<PeriodRow[]>(() => {
    if (!timeseries) return [];
    const periods = new Set<string>();
    for (const s of timeseries.series) for (const p of s.points) periods.add(p.period);
    const byPeriod = new Map<string, PeriodRow>();
    for (const period of [...periods].sort()) byPeriod.set(period, { period, values: {} });
    for (const s of timeseries.series) {
      for (const p of s.points) {
        const row = byPeriod.get(p.period);
        if (row) row.values[s.metric] = p.value;
      }
    }
    return [...byPeriod.values()];
  }, [timeseries]);

  const tableColumns = useMemo<Column<PeriodRow>[]>(() => {
    const metrics = timeseries?.series.map((s) => s.metric) ?? [];
    return [
      { key: "period", header: "Period", render: (r) => r.period },
      ...metrics.map<Column<PeriodRow>>((m) => ({
        key: m,
        header: METRIC_META[m]?.short ?? m,
        align: "right",
        render: (r) => <span style={{ fontVariantNumeric: "tabular-nums" }}>{formatFull(r.values[m] ?? 0)}</span>,
      })),
    ];
  }, [timeseries]);

  return (
    <Card>
      <CardHeader
        title="Engagement over time"
        subtitle="One facet per metric — each with its own scale."
        actions={
          <div style={{ display: "flex", gap: 8, alignItems: "center" }}>
            <div className="sm-viewtoggle" role="group" aria-label="Chart or table view">
              <Button variant={view === "chart" ? "primary" : "subtle"} size="sm" onClick={() => setView("chart")} aria-pressed={view === "chart"}>
                Chart
              </Button>
              <Button variant={view === "table" ? "primary" : "subtle"} size="sm" onClick={() => setView("table")} aria-pressed={view === "table"}>
                Table
              </Button>
            </div>
            <Button
              variant="subtle"
              size="sm"
              disabled={!timeseries || timeseries.series.length === 0}
              onClick={() => timeseries && downloadCsv(`${csvName}-timeseries.csv`, timeSeriesToCsv(timeseries))}
            >
              Export CSV
            </Button>
          </div>
        }
      />
      <CardBody>
        <div className="sm-chips" role="group" aria-label="Metrics to chart">
          {COUNT_METRICS.map((m) => {
            const on = selected.includes(m);
            return (
              <button key={m} type="button" className="sm-chip" aria-pressed={on} onClick={() => onToggleMetric(m)}>
                {METRIC_META[m].label}
              </button>
            );
          })}
        </div>

        {error ? (
          <ErrorState error={error} onRetry={onRetry} title="Couldn't load the time series" />
        ) : loading || !timeseries ? (
          <div className="sm-smgrid" aria-hidden="true">
            {(selected.length ? selected : COUNT_METRICS.slice(0, 4)).map((m) => (
              <Skeleton key={m} height={150} label={`Loading ${METRIC_META[m].label}`} />
            ))}
          </div>
        ) : selected.length === 0 ? (
          <div className="sm-state">Select at least one metric to chart.</div>
        ) : view === "chart" ? (
          <div className="sm-smgrid">
            {timeseries.series.map((s) => (
              <LineChart
                key={s.metric}
                title={METRIC_META[s.metric]?.label ?? s.metric}
                points={s.points}
                describe={`${METRIC_META[s.metric]?.label ?? s.metric} per ${timeseries.range.granularity} from ${timeseries.range.from} to ${timeseries.range.to}.`}
              />
            ))}
          </div>
        ) : (
          <DataTable
            columns={tableColumns}
            rows={tableRows}
            rowKey={(r) => r.period}
            caption="Metric values per period (server aggregates)"
            empty="No activity recorded in this range."
          />
        )}
      </CardBody>
    </Card>
  );
}
