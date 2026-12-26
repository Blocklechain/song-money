"use client";

/**
 * Date-range + granularity filter (SPEC §12 date-range filtering). Emits a
 * normalised `DateRange` the dashboard hands to the server; the server computes
 * every aggregate over it. Presets cover the common windows; a custom range is
 * validated (from ≤ to, bounded span) and errors are shown inline rather than
 * silently coerced.
 */
import { useState } from "react";
import type { AnalyticsGranularity } from "@songmoney/contracts";
import { Field, Input, Select } from "@/components/ui";
import {
  RANGE_PRESETS,
  defaultGranularity,
  defaultRange,
  presetRange,
  validateCustomRange,
  type DateRange,
  type RangePreset,
} from "../dateRange";

export function DateRangeControl({
  range,
  onChange,
  today,
}: {
  range: DateRange;
  onChange: (range: DateRange) => void;
  today: Date;
}) {
  const [preset, setPreset] = useState<RangePreset>("30d");
  const [customFrom, setCustomFrom] = useState(range.from);
  const [customTo, setCustomTo] = useState(range.to);
  const [customError, setCustomError] = useState<string | null>(null);

  function pickPreset(next: RangePreset) {
    setPreset(next);
    setCustomError(null);
    if (next === "custom") {
      setCustomFrom(range.from);
      setCustomTo(range.to);
      return;
    }
    const { from, to } = presetRange(next, today);
    onChange({ from, to, granularity: defaultGranularity(from, to) });
  }

  function applyCustom(from: string, to: string) {
    const res = validateCustomRange(from, to, range.granularity);
    if (!res.ok) {
      setCustomError(res.error);
      return;
    }
    setCustomError(null);
    onChange(res.range);
  }

  return (
    <>
      <div className="sm-viz__filters">
        <Field label="Date range" htmlFor="sm-range">
          <Select id="sm-range" value={preset} onChange={(e) => pickPreset(e.target.value as RangePreset)}>
            {RANGE_PRESETS.map((p) => (
              <option key={p.value} value={p.value}>
                {p.label}
              </option>
            ))}
          </Select>
        </Field>
        <Field label="Granularity" htmlFor="sm-granularity">
          <Select
            id="sm-granularity"
            value={range.granularity}
            onChange={(e) => onChange({ ...range, granularity: e.target.value as AnalyticsGranularity })}
          >
            <option value="day">Daily</option>
            <option value="week">Weekly</option>
            <option value="month">Monthly</option>
          </Select>
        </Field>
      </div>

      {preset === "custom" && (
        <div className="sm-viz__custom">
          <Field label="From" htmlFor="sm-from" error={customError ?? undefined}>
            <Input
              id="sm-from"
              type="date"
              value={customFrom}
              onChange={(e) => setCustomFrom(e.target.value)}
              onBlur={() => applyCustom(customFrom, customTo)}
            />
          </Field>
          <Field label="To" htmlFor="sm-to">
            <Input
              id="sm-to"
              type="date"
              value={customTo}
              onChange={(e) => setCustomTo(e.target.value)}
              onBlur={() => applyCustom(customFrom, customTo)}
            />
          </Field>
        </div>
      )}
    </>
  );
}

export { defaultRange };
