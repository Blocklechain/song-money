"use client";

/**
 * Aggregate metric tiles (SPEC §12). Each tile shows ONE server-computed figure
 * for the selected scope + range. Values are read straight off the summary
 * response (`summary.metrics` + the `unique_listeners` field); a metric the
 * server did not return renders as a true 0 (zero means zero — SPEC §16/§24).
 * Nothing here sums or derives.
 */
import type { AnalyticsMetricKind, AnalyticsSummaryResponse } from "@songmoney/contracts";
import { formatMetric, METRIC_META, SUMMARY_TILE_ORDER } from "../metrics";
import { ErrorState, Skeleton } from "./States";

function valueFor(summary: AnalyticsSummaryResponse, metric: AnalyticsMetricKind): number {
  if (metric === "unique_listeners") return summary.summary.unique_listeners;
  return summary.summary.metrics[metric] ?? 0;
}

export function MetricTiles({
  summary,
  loading,
  error,
  onRetry,
}: {
  summary: AnalyticsSummaryResponse | null;
  loading: boolean;
  error: unknown;
  onRetry?: () => void;
}) {
  if (error) return <ErrorState error={error} onRetry={onRetry} title="Couldn't load the summary" />;

  if (loading || !summary) {
    return (
      <div className="sm-tiles" aria-hidden="true">
        {SUMMARY_TILE_ORDER.map((m) => (
          <Skeleton key={m} height={86} label={`Loading ${METRIC_META[m].label}`} />
        ))}
      </div>
    );
  }

  return (
    <div className="sm-tiles">
      {SUMMARY_TILE_ORDER.map((metric) => {
        const meta = METRIC_META[metric];
        const value = valueFor(summary, metric);
        const zero = value === 0;
        return (
          <div className="sm-tile" key={metric}>
            <span className="sm-tile__label">
              <span className="sm-tile__dot" aria-hidden="true" />
              {meta.label}
            </span>
            <span className={`sm-tile__value${zero ? " sm-tile__value--zero" : ""}`} title={meta.hint}>
              {formatMetric(metric, value)}
            </span>
            {meta.outboundLink && <span className="sm-tile__note">On-platform clicks — not streams/follows</span>}
          </div>
        );
      })}
    </div>
  );
}
