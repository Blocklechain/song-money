"use client";

/**
 * Difficulty distribution (SPEC §12) for ONE song — the server's per-song
 * `difficulty_distribution` (completed-play counts by difficulty). Difficulty is
 * ORDERED (easy→hard), so it uses a validated single-hue ORDINAL ramp (light→dark
 * encodes increasing difficulty), never arbitrary categorical hues. The counts
 * come straight from the server; this does not sum across songs.
 *
 * Two forms: `DifficultyStrip` is a compact inline segmented bar for a table
 * cell; `DifficultyBars` is the full labelled bar list. Both expose the numbers
 * in text so identity never rests on color alone.
 */
import type { Difficulty } from "@songmoney/contracts";
import { formatFull } from "../metrics";

const ORDER: readonly Difficulty[] = ["easy", "medium", "hard"];
const ORD_VAR: Record<Difficulty, string> = {
  easy: "var(--ord-2)",
  medium: "var(--ord-3)",
  hard: "var(--ord-4)",
};

type Dist = Partial<Record<Difficulty, number>>;

function rows(dist: Dist): Array<{ k: Difficulty; v: number }> {
  return ORDER.map((k) => ({ k, v: dist[k] ?? 0 }));
}

/** Compact inline strip for dense rows; the accessible label carries the counts. */
export function DifficultyStrip({ dist }: { dist: Dist }) {
  const data = rows(dist);
  const total = data.reduce((s, r) => s + r.v, 0);
  const label = `Completed by difficulty — ${data.map((r) => `${r.k} ${formatFull(r.v)}`).join(", ")}`;
  if (total === 0) {
    return (
      <span className="sm-chart__peak" title={label}>
        —
      </span>
    );
  }
  return (
    <span
      role="img"
      aria-label={label}
      title={label}
      style={{ display: "inline-flex", gap: 2, width: 96, height: 12, verticalAlign: "middle" }}
    >
      {data.map((r) => (
        <span
          key={r.k}
          style={{
            flex: r.v,
            minWidth: r.v > 0 ? 3 : 0,
            background: ORD_VAR[r.k],
            borderRadius: 2,
          }}
        />
      ))}
    </span>
  );
}

/** Full labelled difficulty bars (easy→hard), each with its count. */
export function DifficultyBars({ dist }: { dist: Dist }) {
  const data = rows(dist);
  const max = data.reduce((m, r) => Math.max(m, r.v), 0);
  const total = data.reduce((s, r) => s + r.v, 0);
  if (total === 0) {
    return <div className="sm-state">No completed plays in this range.</div>;
  }
  return (
    <div className="sm-bars" role="img" aria-label={`Completed plays by difficulty: ${data.map((r) => `${r.k} ${formatFull(r.v)}`).join(", ")}`}>
      {data.map((r) => (
        <div className="sm-bar__row" key={r.k}>
          <span className="sm-bar__name">{r.k}</span>
          <span className="sm-bar__track">
            <span className="sm-bar__fill" style={{ width: `${max === 0 ? 0 : (r.v / max) * 100}%`, background: ORD_VAR[r.k] }} />
          </span>
          <span className="sm-bar__val">{formatFull(r.v)}</span>
        </div>
      ))}
    </div>
  );
}
