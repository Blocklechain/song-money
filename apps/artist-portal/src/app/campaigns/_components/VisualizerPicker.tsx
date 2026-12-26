"use client";

import { DEFAULT_VISUALIZER_PALETTE, type VisualizerPalette } from "@songmoney/contracts";
import { Field, Select } from "@/components/ui";
import { VISUALIZER_INTENSITY_OPTIONS, VISUALIZER_MODE_OPTIONS } from "./format";
import { VisualizerPreview } from "./VisualizerPreview";
import styles from "./campaigns.module.css";

/**
 * The campaign visualizer value: mode / intensity / palette, each nullable so a
 * campaign can INHERIT the per-song default where it sets nothing (mirrors the
 * nullable `CampaignVisualizerDefaults` + `CampaignSongVisualizerOverride`
 * shapes in `@songmoney/contracts`). The artist previews the palette before
 * publishing (SPEC §7/§11).
 */
export interface VisualizerValue {
  mode: string | null;
  intensity: string | null;
  palette: VisualizerPalette | null;
}

export const EMPTY_VISUALIZER: VisualizerValue = { mode: null, intensity: null, palette: null };

const SWATCHES: ReadonlyArray<{ key: keyof VisualizerPalette; label: string }> = [
  { key: "primary", label: "Primary" },
  { key: "secondary", label: "Secondary" },
  { key: "accent", label: "Accent" },
  { key: "background", label: "Background" },
];

export function VisualizerPicker({
  value,
  onChange,
  idPrefix = "viz",
  label = "Campaign visualizer",
  hint,
}: {
  value: VisualizerValue;
  onChange: (next: VisualizerValue) => void;
  idPrefix?: string;
  label?: string;
  hint?: string;
}) {
  const paletteOn = value.palette !== null;
  const previewPalette = value.palette ?? DEFAULT_VISUALIZER_PALETTE;

  function setPaletteEnabled(on: boolean) {
    onChange({ ...value, palette: on ? { ...DEFAULT_VISUALIZER_PALETTE } : null });
  }
  function setColor(key: keyof VisualizerPalette, color: string) {
    const base = value.palette ?? DEFAULT_VISUALIZER_PALETTE;
    onChange({ ...value, palette: { ...base, [key]: color } });
  }

  return (
    <div>
      <p className={styles.stepHint} style={{ marginBottom: 10 }}>
        <strong style={{ color: "var(--text)" }}>{label}.</strong> {hint}
      </p>
      <div className={styles.vizGrid}>
        <Select
          label="Mode"
          value={value.mode ?? ""}
          onChange={(e) => onChange({ ...value, mode: e.target.value || null })}
        >
          <option value="">Inherit song default (Bars)</option>
          {VISUALIZER_MODE_OPTIONS.map((o) => (
            <option key={o.value} value={o.value}>
              {o.label}
            </option>
          ))}
        </Select>
        <Select
          label="Intensity"
          value={value.intensity ?? ""}
          onChange={(e) => onChange({ ...value, intensity: e.target.value || null })}
        >
          <option value="">Inherit (Standard)</option>
          {VISUALIZER_INTENSITY_OPTIONS.map((o) => (
            <option key={o.value} value={o.value}>
              {o.label}
            </option>
          ))}
        </Select>
      </div>

      <div style={{ marginTop: 14 }}>
        <label className={styles.inlineCheck}>
          <input
            type="checkbox"
            checked={paletteOn}
            onChange={(e) => setPaletteEnabled(e.target.checked)}
          />
          Set a custom palette for this campaign
        </label>
      </div>

      {paletteOn && (
        <Field label="Palette" htmlFor={`${idPrefix}-palette`}>
          <div className={styles.palette} id={`${idPrefix}-palette`}>
            {SWATCHES.map((s) => (
              <label key={s.key} className={styles.swatch}>
                {s.label}
                <input
                  type="color"
                  aria-label={`${s.label} color`}
                  value={previewPalette[s.key]}
                  onChange={(e) => setColor(s.key, e.target.value)}
                />
              </label>
            ))}
          </div>
        </Field>
      )}

      <div style={{ marginTop: 12 }}>
        <VisualizerPreview palette={previewPalette} mode={value.mode ?? "bars"} />
      </div>
    </div>
  );
}
