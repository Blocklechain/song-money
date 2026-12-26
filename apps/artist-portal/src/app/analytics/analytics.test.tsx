import { describe, expect, it } from "vitest";
import { render, screen } from "@testing-library/react";
import type { AnalyticsSummaryResponse, AnalyticsTimeSeriesResponse } from "@songmoney/contracts";
import {
  COUNT_METRICS,
  DEFAULT_TIMESERIES_METRICS,
  SUMMARY_TILE_ORDER,
  formatCount,
  formatFull,
  formatMetric,
  formatRate,
  isCountMetric,
} from "./metrics";
import {
  defaultGranularity,
  defaultRange,
  presetRange,
  spanDays,
  validateCustomRange,
} from "./dateRange";
import { csvCell, summaryToCsv, timeSeriesToCsv, toCsv } from "./csv";
import { MetricTiles } from "./components/MetricTiles";
import { LineChart } from "./components/LineChart";
import { DifficultyBars } from "./components/DifficultyStrip";
import { VizStyles } from "./components/VizStyles";

/* ── metrics ─────────────────────────────────────────────────────────────── */
describe("analytics metrics", () => {
  it("only offers stored COUNT metrics for the time series (no derived ones)", () => {
    expect(COUNT_METRICS).not.toContain("completion_rate");
    expect(COUNT_METRICS).not.toContain("unique_listeners");
    expect(COUNT_METRICS).not.toContain("average_score");
    expect(COUNT_METRICS).toContain("gameplay_starts");
    expect(isCountMetric("gameplay_starts")).toBe(true);
    expect(isCountMetric("completion_rate")).toBe(false);
    for (const m of DEFAULT_TIMESERIES_METRICS) expect(isCountMetric(m)).toBe(true);
  });

  it("formats counts compactly and rates as clamped percents", () => {
    expect(formatCount(0)).toBe("0");
    expect(formatCount(9999)).toBe("9,999");
    expect(formatCount(12900)).toBe("12.9K");
    expect(formatCount(4_200_000)).toBe("4.2M");
    expect(formatFull(1234567)).toBe("1,234,567");
    expect(formatRate(0.1234)).toBe("12.3%");
    expect(formatRate(2)).toBe("100%");
    expect(formatRate(-1)).toBe("0%");
    expect(formatMetric("completion_rate", 0.5)).toBe("50%");
    expect(formatMetric("unlocks", 2500)).toBe("2,500");
  });
});

/* ── date range ──────────────────────────────────────────────────────────── */
describe("analytics date range", () => {
  const today = new Date("2026-03-15T12:00:00.000Z");

  it("builds inclusive preset ranges anchored to today", () => {
    expect(presetRange("7d", today)).toEqual({ from: "2026-03-09", to: "2026-03-15" });
    expect(presetRange("30d", today)).toEqual({ from: "2026-02-14", to: "2026-03-15" });
    expect(presetRange("mtd", today)).toEqual({ from: "2026-03-01", to: "2026-03-15" });
    expect(spanDays("2026-03-09", "2026-03-15")).toBe(7);
  });

  it("chooses granularity by span and a sane default range", () => {
    expect(defaultGranularity("2026-03-01", "2026-03-10")).toBe("day");
    expect(defaultGranularity("2026-01-01", "2026-03-01")).toBe("week");
    expect(defaultGranularity("2026-01-01", "2026-12-01")).toBe("month");
    expect(defaultRange("30d", today).granularity).toBe("day");
  });

  it("validates custom ranges instead of silently coercing", () => {
    expect(validateCustomRange("2026-03-10", "2026-03-01", "day").ok).toBe(false);
    expect(validateCustomRange("nope", "2026-03-01", "day").ok).toBe(false);
    const good = validateCustomRange("2026-03-01", "2026-03-10", "week");
    expect(good.ok).toBe(true);
    if (good.ok) expect(good.range.granularity).toBe("week");
  });
});

/* ── csv ─────────────────────────────────────────────────────────────────── */
describe("analytics csv", () => {
  it("quotes only cells that need it (RFC 4180)", () => {
    expect(csvCell("plain")).toBe("plain");
    expect(csvCell('a,b')).toBe('"a,b"');
    expect(csvCell('she said "hi"')).toBe('"she said ""hi"""');
    expect(toCsv(["a", "b"], [[1, 2]])).toBe("a,b\r\n1,2\r\n");
  });

  it("serialises summary and time series from server values only", () => {
    const summary = makeSummary({ gameplay_starts: 10, completed_plays: 4, completion_rate: 0.4 }, 7);
    const csv = summaryToCsv(summary);
    expect(csv).toContain("unique_listeners,Unique listeners,7");
    expect(csv).toContain("gameplay_starts,Gameplay starts,10");

    const ts = makeSeries();
    const tcsv = timeSeriesToCsv(ts);
    expect(tcsv.split("\r\n")[0]).toBe("period,Gameplay starts");
    expect(tcsv).toContain("2026-03-01,5");
    expect(tcsv).toContain("2026-03-02,0"); // gap filled faithfully to the server's 0
  });
});

/* ── rendering (honest zero / empty states) ──────────────────────────────── */
describe("analytics rendering", () => {
  it("renders a tile per summary metric and shows true zeros", () => {
    render(
      <>
        <VizStyles />
        <MetricTiles summary={makeSummary({}, 0)} loading={false} error={null} />
      </>,
    );
    // One tile per metric in the fixed order, including a zero completion rate.
    expect(screen.getByText("Gameplay starts")).toBeInTheDocument();
    expect(screen.getByText("Completion rate")).toBeInTheDocument();
    expect(screen.getAllByText("0").length).toBeGreaterThan(0);
    expect(screen.getByText("0%")).toBeInTheDocument();
    expect(SUMMARY_TILE_ORDER).toContain("unique_listeners");
  });

  it("shows an honest error (not fake numbers) when the summary fails", () => {
    render(<MetricTiles summary={null} loading={false} error={new Error("boom")} />);
    expect(screen.getByRole("alert")).toHaveTextContent(/boom/i);
  });

  it("a line chart with no points says so rather than drawing a flat fake", () => {
    render(<LineChart title="Gameplay starts" points={[]} describe="test" />);
    expect(screen.getByText(/no data in this range/i)).toBeInTheDocument();
  });

  it("renders difficulty bars with the server counts and an accessible label", () => {
    render(
      <>
        <VizStyles />
        <DifficultyBars dist={{ easy: 3, medium: 1, hard: 0 }} />
      </>,
    );
    expect(screen.getByRole("img", { name: /easy 3, medium 1, hard 0/i })).toBeInTheDocument();
  });
});

/* ── fixtures ────────────────────────────────────────────────────────────── */
function makeSummary(
  metrics: AnalyticsSummaryResponse["summary"]["metrics"],
  unique: number,
): AnalyticsSummaryResponse {
  return {
    summary: {
      scope: "artist",
      scope_id: "00000000-0000-0000-0000-000000000001",
      range: { from: "2026-03-01", to: "2026-03-10", granularity: "day" },
      metrics,
      unique_listeners: unique,
    },
    server_time: "2026-03-10T00:00:00.000Z",
  };
}

function makeSeries(): AnalyticsTimeSeriesResponse {
  return {
    scope: "artist",
    scope_id: "00000000-0000-0000-0000-000000000001",
    range: { from: "2026-03-01", to: "2026-03-02", granularity: "day" },
    series: [
      {
        metric: "gameplay_starts",
        points: [
          { period: "2026-03-01", value: 5 },
          { period: "2026-03-02", value: 0 },
        ],
      },
    ],
    server_time: "2026-03-02T00:00:00.000Z",
  };
}
