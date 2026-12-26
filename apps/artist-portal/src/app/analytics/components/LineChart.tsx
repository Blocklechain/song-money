"use client";

/**
 * Single-series time-series chart (SPEC §12 time-series). One metric per chart —
 * so every facet in a small-multiples grid keeps ONE axis and one hue (the
 * dataviz "never a dual-axis / one hue for a single series" rules). Marks follow
 * the spec: 2px line, 10%-opacity area wash, an end dot with a 2px surface ring,
 * hairline solid grid, selective labels (peak + endpoints only), and a
 * crosshair+tooltip hover layer. Values are SERVER points; nothing is computed
 * beyond pixel geometry.
 */
import { useId, useMemo, useRef, useState } from "react";
import type { AnalyticsTimeSeriesPoint } from "@songmoney/contracts";
import { formatCount, formatFull } from "../metrics";

const W = 320;
const H = 150;
const PAD = { top: 12, right: 14, bottom: 22, left: 40 };
const PLOT_W = W - PAD.left - PAD.right;
const PLOT_H = H - PAD.top - PAD.bottom;

interface Hover {
  index: number;
  clientX: number;
  clientY: number;
}

export function LineChart({
  title,
  points,
  describe,
}: {
  title: string;
  points: AnalyticsTimeSeriesPoint[];
  /** Accessible one-line description of what the series shows. */
  describe: string;
}) {
  const [hover, setHover] = useState<Hover | null>(null);
  const svgRef = useRef<SVGSVGElement | null>(null);
  const titleId = useId();

  const geom = useMemo(() => {
    const n = points.length;
    const max = points.reduce((m, p) => Math.max(m, p.value), 0);
    // A clean top-of-axis so the single y tick reads nicely; keep >= 1 so a flat
    // zero series still draws a baseline rather than dividing by zero.
    const top = niceMax(max);
    const x = (i: number) => (n <= 1 ? PAD.left + PLOT_W / 2 : PAD.left + (i / (n - 1)) * PLOT_W);
    const y = (v: number) => PAD.top + PLOT_H - (top === 0 ? 0 : (v / top) * PLOT_H);
    return { n, max, top, x, y };
  }, [points]);

  if (points.length === 0) {
    return (
      <div className="sm-chart">
        <div className="sm-chart__head">
          <span className="sm-chart__title">{title}</span>
        </div>
        <div className="sm-state">No data in this range.</div>
      </div>
    );
  }

  const linePath = points.map((p, i) => `${i === 0 ? "M" : "L"}${geom.x(i).toFixed(1)},${geom.y(p.value).toFixed(1)}`).join(" ");
  const areaPath = `${linePath} L${geom.x(geom.n - 1).toFixed(1)},${(PAD.top + PLOT_H).toFixed(1)} L${geom.x(0).toFixed(1)},${(PAD.top + PLOT_H).toFixed(1)} Z`;
  const lastIdx = geom.n - 1;
  const firstPoint = points[0]!;
  const lastPoint = points[lastIdx]!;

  function onMove(e: React.PointerEvent<SVGRectElement>) {
    const svg = svgRef.current;
    if (!svg) return;
    const rect = svg.getBoundingClientRect();
    const relX = ((e.clientX - rect.left) / rect.width) * W; // back to viewBox units
    const ratio = geom.n <= 1 ? 0 : (relX - PAD.left) / PLOT_W;
    const idx = Math.max(0, Math.min(geom.n - 1, Math.round(ratio * (geom.n - 1))));
    setHover({ index: idx, clientX: e.clientX, clientY: e.clientY });
  }

  const hv = hover ? points[hover.index] : null;

  return (
    <div className="sm-chart">
      <div className="sm-chart__head">
        <span className="sm-chart__title" id={titleId}>
          {title}
        </span>
        <span className="sm-chart__peak">peak {formatCount(geom.max)}</span>
      </div>
      <svg
        ref={svgRef}
        viewBox={`0 0 ${W} ${H}`}
        role="img"
        aria-labelledby={titleId}
        aria-describedby={`${titleId}-desc`}
        style={{ touchAction: "none" }}
      >
        <desc id={`${titleId}-desc`}>{describe}</desc>
        {/* y gridline at top + baseline */}
        <line className="sm-chart__grid" x1={PAD.left} y1={PAD.top} x2={W - PAD.right} y2={PAD.top} />
        <line className="sm-chart__axis" x1={PAD.left} y1={PAD.top + PLOT_H} x2={W - PAD.right} y2={PAD.top + PLOT_H} />
        <text className="sm-chart__ticklabel" x={PAD.left - 5} y={PAD.top + 3} textAnchor="end">
          {formatCount(geom.top)}
        </text>
        <text className="sm-chart__ticklabel" x={PAD.left - 5} y={PAD.top + PLOT_H + 3} textAnchor="end">
          0
        </text>
        {/* x endpoints */}
        <text className="sm-chart__ticklabel" x={PAD.left} y={H - 6} textAnchor="start">
          {shortDay(firstPoint.period)}
        </text>
        {geom.n > 1 && (
          <text className="sm-chart__ticklabel" x={W - PAD.right} y={H - 6} textAnchor="end">
            {shortDay(lastPoint.period)}
          </text>
        )}
        <path className="sm-chart__area" d={areaPath} />
        <path className="sm-chart__line" d={linePath} />
        {/* end dot (identity + current value anchor) */}
        <circle className="sm-chart__dot" cx={geom.x(lastIdx)} cy={geom.y(lastPoint.value)} r={4} />
        {/* crosshair */}
        {hv && (
          <line className="sm-chart__crosshair" x1={geom.x(hover!.index)} y1={PAD.top} x2={geom.x(hover!.index)} y2={PAD.top + PLOT_H} />
        )}
        {hv && <circle className="sm-chart__dot" cx={geom.x(hover!.index)} cy={geom.y(hv.value)} r={4} />}
        {/* hover hit area (bigger than the marks) */}
        <rect
          className="sm-chart__hit"
          x={PAD.left}
          y={PAD.top}
          width={PLOT_W}
          height={PLOT_H}
          onPointerMove={onMove}
          onPointerLeave={() => setHover(null)}
        />
      </svg>
      {hv && hover && (
        <div className="sm-tip" style={{ left: hover.clientX, top: hover.clientY }} role="status">
          <div className="sm-tip__period">{hv.period}</div>
          <div className="sm-tip__value">{formatFull(hv.value)}</div>
        </div>
      )}
    </div>
  );
}

/** Round a max up to a clean axis top (1/2/5 × 10ⁿ). */
function niceMax(max: number): number {
  if (max <= 0) return 0;
  const pow = Math.pow(10, Math.floor(Math.log10(max)));
  const n = max / pow;
  const step = n <= 1 ? 1 : n <= 2 ? 2 : n <= 5 ? 5 : 10;
  return step * pow;
}

/** `YYYY-MM-DD` → `MMM D` (chart tick); passes through anything else. */
function shortDay(period: string): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(period);
  if (!m) return period;
  const d = new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])));
  return d.toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: "UTC" });
}
