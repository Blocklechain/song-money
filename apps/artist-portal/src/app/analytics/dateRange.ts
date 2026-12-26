/**
 * Date-range filter helpers (SPEC §12 date-range filtering). PURE — no React, no
 * IO. The range is only a QUERY INPUT to the server; the server computes every
 * aggregate over it (SPEC §16). "Today" is supplied by the caller so the picker
 * can anchor to the latest server time it has observed rather than drift on the
 * client clock.
 */
import type { AnalyticsGranularity } from "@songmoney/contracts";

export type RangePreset = "7d" | "30d" | "90d" | "mtd" | "custom";

export interface DateRange {
  from: string; // YYYY-MM-DD (inclusive)
  to: string; // YYYY-MM-DD (inclusive)
  granularity: AnalyticsGranularity;
}

export interface PresetOption {
  value: RangePreset;
  label: string;
}

export const RANGE_PRESETS: readonly PresetOption[] = [
  { value: "7d", label: "Last 7 days" },
  { value: "30d", label: "Last 30 days" },
  { value: "90d", label: "Last 90 days" },
  { value: "mtd", label: "Month to date" },
  { value: "custom", label: "Custom range" },
];

const DAY_MS = 86_400_000;
const MAX_SPAN_DAYS = 400; // mirrors the server's enumerateDays cap

/** The UTC `YYYY-MM-DD` for a Date. */
export function isoDay(date: Date): string {
  return date.toISOString().slice(0, 10);
}

/** Parse a `YYYY-MM-DD` to its UTC-midnight epoch, or NaN. */
function parseDay(day: string): number {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) return Number.NaN;
  return Date.parse(`${day}T00:00:00.000Z`);
}

/** Inclusive day count of a range (1 for a single day), or 0 if invalid. */
export function spanDays(from: string, to: string): number {
  const a = parseDay(from);
  const b = parseDay(to);
  if (Number.isNaN(a) || Number.isNaN(b) || b < a) return 0;
  return Math.round((b - a) / DAY_MS) + 1;
}

/**
 * A sensible default granularity for a span so a time series never renders
 * hundreds of day-buckets: day up to ~45 days, week up to ~180, month beyond.
 */
export function defaultGranularity(from: string, to: string): AnalyticsGranularity {
  const span = spanDays(from, to);
  if (span <= 45) return "day";
  if (span <= 180) return "week";
  return "month";
}

/** The `{from,to}` for a preset relative to `today` (inclusive, today = `to`). */
export function presetRange(preset: Exclude<RangePreset, "custom">, today: Date): { from: string; to: string } {
  const to = isoDay(today);
  if (preset === "mtd") {
    const first = new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), 1));
    return { from: isoDay(first), to };
  }
  const days = preset === "7d" ? 7 : preset === "90d" ? 90 : 30;
  const fromMs = parseDay(to) - (days - 1) * DAY_MS;
  return { from: isoDay(new Date(fromMs)), to };
}

/** The full default range (preset applied + default granularity). */
export function defaultRange(preset: Exclude<RangePreset, "custom">, today: Date): DateRange {
  const { from, to } = presetRange(preset, today);
  return { from, to, granularity: defaultGranularity(from, to) };
}

/**
 * Validate / clamp a user-entered custom range. Returns the normalised range or
 * an error message — never silently swaps bad input for a fake range.
 */
export function validateCustomRange(
  from: string,
  to: string,
  granularity: AnalyticsGranularity,
): { ok: true; range: DateRange } | { ok: false; error: string } {
  const a = parseDay(from);
  const b = parseDay(to);
  if (Number.isNaN(a)) return { ok: false, error: "Enter a valid start date (YYYY-MM-DD)." };
  if (Number.isNaN(b)) return { ok: false, error: "Enter a valid end date (YYYY-MM-DD)." };
  if (b < a) return { ok: false, error: "The end date must be on or after the start date." };
  if (spanDays(from, to) > MAX_SPAN_DAYS) {
    return { ok: false, error: `Choose a range of ${MAX_SPAN_DAYS} days or fewer.` };
  }
  return { ok: true, range: { from, to, granularity } };
}

export { MAX_SPAN_DAYS };
