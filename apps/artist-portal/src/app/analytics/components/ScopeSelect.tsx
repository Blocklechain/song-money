"use client";

/**
 * Scope selector (SPEC §12). Switches the summary + time series between the
 * whole catalog (artist scope) and a single campaign. Both are owner-scoped,
 * server-authoritative reads. Campaign options come from the artist's own
 * campaigns; a song scope is reachable from the per-song breakdown once that
 * server seam is wired (see the build report).
 */
import type { AnalyticsScope } from "@songmoney/contracts";
import { Field, Select } from "@/components/ui";

export interface ScopeOption {
  key: string;
  label: string;
  scope: AnalyticsScope;
  scopeId: string;
}

export function ScopeSelect({
  options,
  value,
  onChange,
  loading,
}: {
  options: ScopeOption[];
  value: string;
  onChange: (key: string) => void;
  loading?: boolean;
}) {
  return (
    <Field label="Scope" htmlFor="sm-scope" hint={loading ? "Loading your campaigns…" : undefined}>
      <Select id="sm-scope" value={value} onChange={(e) => onChange(e.target.value)} disabled={loading && options.length <= 1}>
        {options.map((o) => (
          <option key={o.key} value={o.key}>
            {o.label}
          </option>
        ))}
      </Select>
    </Field>
  );
}
