/**
 * PURE session-binding rules (SPEC §16: song & difficulty binding, chart-version
 * binding). Decides whether a ranked session may open against the resolved
 * current chart, independent of any DB — unit-tested headless (SPEC §23).
 */
import { AppError } from "@songmoney/shared";
import type { RankedSessionStart } from "@songmoney/contracts";
import type { CurrentChart, SessionSeed } from "./store.js";

/**
 * Validate a start request against the current published chart.
 *  - No published chart for `(song, difficulty)` → 404.
 *  - The client's `chart_version` is not the current published version → 409
 *    conflict (stale client; it must refresh the catalog before playing ranked).
 * Returns the seed to persist (the chart is pinned server-side, never trusted
 * from the client).
 */
export function bindStart(userId: string, req: RankedSessionStart, current: CurrentChart | null): SessionSeed {
  if (!current) {
    throw AppError.notFound(`No published ${req.difficulty} chart for song ${req.song_id}`);
  }
  if (current.chart_version !== req.chart_version) {
    throw AppError.conflict(
      `Stale chart version: requested ${req.chart_version}, current is ${current.chart_version}. Refresh and retry.`,
      { current_chart_version: current.chart_version },
    );
  }
  return {
    user_id: userId,
    song_id: req.song_id,
    chart_id: current.chart_id,
    difficulty: req.difficulty,
  };
}
