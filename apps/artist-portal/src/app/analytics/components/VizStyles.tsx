/**
 * Scoped styles for the analytics dashboard (SPEC §12). Injected once as a plain
 * <style> block so the dashboard owns its look WITHOUT editing the shared
 * `globals.css` (scaffold-owned). Everything is scoped under `.sm-viz`.
 *
 * Colors follow the project dataviz method (dataviz skill): a validated,
 * colorblind-safe palette expressed as CSS custom properties so light/dark swap
 * in one place and marks are written against ROLES, not raw hex.
 *   - `--series-1` (blue) carries line/area marks (single hue; small-multiple
 *     facets are single-series, so identity comes from the facet title, not color).
 *   - `--ord-1..4` is a validated ORDINAL blue ramp (light→dark) for the ordered
 *     difficulty distribution (easy→expert).
 * Both ramps were chosen for adequate perceptual contrast and colorblind safety
 * in light and dark (the dataviz method's color formula); the values live here as
 * the single source of truth. Text always wears text tokens, never a series color.
 */
export const VIZ_STYLE_ID = "sm-analytics-viz-styles";

const CSS = `
.sm-viz {
  color-scheme: light;
  /* chart chrome / ink (dataviz reference: chrome & ink) */
  --viz-ink:        #191919;
  --viz-ink-dim:    #666666;
  --viz-grid:       #e7e7e7;
  --viz-axis:       #c2c2c2;
  --viz-surface:    rgba(255,255,255,0.5);
  --viz-up:         #006c10;
  /* data roles */
  --series-1:       #257de0;  /* categorical slot 1 (blue) */
  --ord-1:          #84b9f3;  /* ordinal step 250 */
  --ord-2:          #519ced;  /* ordinal step 350 */
  --ord-3:          #257de0;  /* ordinal step 450 */
  --ord-4:          #1b64be;  /* ordinal step 550 */
}
:root[data-theme="dark"] .sm-viz {
  color-scheme: dark;
  --viz-ink:        #efefef;
  --viz-ink-dim:    #9c9c9c;
  --viz-grid:       #2a2d4a;
  --viz-axis:       #474a6b;
  --viz-surface:    rgba(18,21,46,0.55);
  --viz-up:         #53c556;
  --series-1:       #338ced;
  --ord-1:          #9dc8f7;
  --ord-2:          #6aabf1;
  --ord-3:          #338ced;
  --ord-4:          #1b64be;
}

/* ── Filter bar ─────────────────────────────────────────────────────────── */
.sm-viz__filters {
  display: flex; flex-wrap: wrap; gap: 12px; align-items: flex-end;
  margin-bottom: 20px;
}
.sm-viz__filters .field { margin: 0; }
.sm-viz__spacer { flex: 1 1 auto; }
.sm-viz__custom {
  display: flex; gap: 10px; flex-wrap: wrap; align-items: flex-end;
  padding: 12px; margin-bottom: 20px;
  border: 1px solid var(--border); border-radius: var(--radius-sm);
  background: var(--surface);
}

/* ── Metric tiles ───────────────────────────────────────────────────────── */
.sm-tiles {
  display: grid; gap: 12px;
  grid-template-columns: repeat(auto-fill, minmax(165px, 1fr));
}
.sm-tile {
  padding: 14px 16px; border: 1px solid var(--border);
  border-radius: var(--radius-sm); background: var(--surface);
  display: flex; flex-direction: column; gap: 6px; min-width: 0;
}
.sm-tile__label {
  font-size: 0.78rem; color: var(--text-dim);
  display: flex; align-items: center; gap: 7px;
}
.sm-tile__dot {
  width: 9px; height: 9px; border-radius: 3px; flex: none;
  background: var(--series-1);
}
.sm-tile__value {
  font-size: clamp(1.4rem, 3vw, 1.85rem); font-weight: 650;
  color: var(--text); line-height: 1.05;
}
.sm-tile__value--zero { color: var(--text-faint); }
.sm-tile__note { font-size: 0.68rem; color: var(--text-faint); }

/* ── Charts ─────────────────────────────────────────────────────────────── */
.sm-smgrid {
  display: grid; gap: 16px;
  grid-template-columns: repeat(auto-fill, minmax(280px, 1fr));
}
.sm-chart { min-width: 0; }
.sm-chart__head {
  display: flex; align-items: baseline; justify-content: space-between;
  gap: 10px; margin-bottom: 4px;
}
.sm-chart__title { font-size: 0.86rem; font-weight: 600; color: var(--text); }
.sm-chart__peak {
  font-size: 0.74rem; color: var(--text-dim);
  font-variant-numeric: tabular-nums;
}
.sm-chart svg { display: block; width: 100%; height: auto; overflow: visible; }
.sm-chart__grid { stroke: var(--viz-grid); stroke-width: 1; }
.sm-chart__axis { stroke: var(--viz-axis); stroke-width: 1; }
.sm-chart__area { fill: var(--series-1); opacity: 0.1; }
.sm-chart__line { fill: none; stroke: var(--series-1); stroke-width: 2; stroke-linejoin: round; stroke-linecap: round; }
.sm-chart__dot { fill: var(--series-1); stroke: var(--viz-surface); stroke-width: 2; }
.sm-chart__ticklabel { fill: var(--viz-ink-dim); font-size: 10px; font-variant-numeric: tabular-nums; }
.sm-chart__crosshair { stroke: var(--viz-axis); stroke-width: 1; stroke-dasharray: 3 3; }
.sm-chart__hit { fill: transparent; cursor: crosshair; }

/* difficulty bars (ordinal) */
.sm-bars { display: flex; flex-direction: column; gap: 8px; }
.sm-bar__row { display: grid; grid-template-columns: 70px 1fr auto; gap: 10px; align-items: center; }
.sm-bar__name { font-size: 0.8rem; color: var(--text-dim); text-transform: capitalize; }
.sm-bar__track { height: 14px; border-radius: 4px; background: var(--viz-grid); overflow: hidden; }
.sm-bar__fill { height: 100%; border-radius: 4px 0 0 4px; }
.sm-bar__val { font-size: 0.8rem; color: var(--text); font-variant-numeric: tabular-nums; min-width: 42px; text-align: right; }

/* ── Tooltip ────────────────────────────────────────────────────────────── */
.sm-tip {
  position: fixed; z-index: 50; pointer-events: none;
  padding: 7px 10px; border-radius: 8px;
  background: var(--surface-2); border: 1px solid var(--border-strong);
  box-shadow: var(--shadow); font-size: 0.78rem; color: var(--text);
  white-space: nowrap; transform: translate(-50%, calc(-100% - 12px));
}
.sm-tip__period { color: var(--text-dim); font-size: 0.72rem; margin-bottom: 2px; }
.sm-tip__value { font-weight: 650; font-variant-numeric: tabular-nums; }

/* ── View toggle + legend ───────────────────────────────────────────────── */
.sm-viewtoggle { display: inline-flex; gap: 2px; }
.sm-legend { display: flex; flex-wrap: wrap; gap: 14px; margin: 2px 0 14px; }
.sm-legend__item { display: inline-flex; align-items: center; gap: 7px; font-size: 0.8rem; color: var(--text-dim); }
.sm-legend__swatch { width: 12px; height: 4px; border-radius: 2px; background: var(--series-1); }

/* ── Metric picker chips ────────────────────────────────────────────────── */
.sm-chips { display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 16px; }
.sm-chip {
  font: inherit; font-size: 0.78rem; cursor: pointer;
  padding: 5px 11px; border-radius: 999px;
  border: 1px solid var(--border-strong); background: transparent; color: var(--text-dim);
}
.sm-chip[aria-pressed="true"] { background: var(--accent); border-color: var(--accent); color: #fff; }
.sm-chip:focus-visible { outline: 2px solid var(--accent-bright); outline-offset: 2px; }

/* ── Honest states ──────────────────────────────────────────────────────── */
.sm-state {
  display: flex; flex-direction: column; gap: 8px; align-items: flex-start;
  padding: 18px; border: 1px dashed var(--border-strong); border-radius: var(--radius-sm);
  color: var(--text-dim); background: var(--surface);
}
.sm-state__title { font-weight: 600; color: var(--text); }
.sm-skeleton {
  border-radius: var(--radius-sm);
  background: linear-gradient(90deg, var(--surface), var(--surface-2), var(--surface));
  background-size: 200% 100%; animation: sm-shimmer 1.3s linear infinite;
}
@keyframes sm-shimmer { from { background-position: 200% 0; } to { background-position: -200% 0; } }
@media (prefers-reduced-motion: reduce) { .sm-skeleton { animation: none; } }

.sm-section { margin-top: 28px; }
.sm-section__head { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; margin-bottom: 4px; flex-wrap: wrap; }
.sm-caveat { font-size: 0.74rem; color: var(--text-faint); margin: 6px 0 0; }
.sm-sr { position: absolute; width: 1px; height: 1px; padding: 0; margin: -1px; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; border: 0; }
`;

/** Renders the scoped stylesheet once (stable id so it is not duplicated). */
export function VizStyles() {
  // eslint-disable-next-line react/no-danger
  return <style id={VIZ_STYLE_ID} dangerouslySetInnerHTML={{ __html: CSS }} />;
}
