"use client";

import {
  DEFAULT_VISUALIZER_PALETTE,
  VisualizerIntensity,
  VisualizerMode,
  type VisualizerConfig,
  type VisualizerPalette,
} from "@songmoney/contracts";
import { Field, Select } from "@/components/ui";

const MODE_LABELS: Record<string, string> = {
  bars: "Bars",
  waveform: "Waveform",
  radial: "Radial",
  particles: "Particles",
  tunnel: "Tunnel",
  starfield: "Starfield",
  liquid: "Liquid",
  pulsegrid: "Pulse grid",
  terrain: "Terrain",
  nebula: "Nebula",
};

const INTENSITY_LABELS: Record<string, string> = {
  subtle: "Subtle (reduced effects)",
  standard: "Standard",
  intense: "Intense",
};

export const DEFAULT_VISUALIZER: VisualizerConfig = {
  mode: "bars",
  intensity: "standard",
  palette: DEFAULT_VISUALIZER_PALETTE,
};

const PALETTE_KEYS: Array<keyof VisualizerPalette> = ["primary", "secondary", "accent", "background"];

/**
 * Reactive-visualizer configuration editor (SPEC §7): one of ten modes, an
 * intensity preset (subtle = reduced effects, for accessibility), and the
 * artist's four-color palette.
 */
export function VisualizerPicker({
  value,
  onChange,
}: {
  value: VisualizerConfig;
  onChange: (next: VisualizerConfig) => void;
}) {
  return (
    <div className="viz-picker">
      <div className="viz-picker__row">
        <Select
          label="Visualizer"
          value={value.mode}
          onChange={(e) => onChange({ ...value, mode: e.target.value as VisualizerConfig["mode"] })}
        >
          {VisualizerMode.options.map((m) => (
            <option key={m} value={m}>
              {MODE_LABELS[m] ?? m}
            </option>
          ))}
        </Select>
        <Select
          label="Intensity"
          value={value.intensity}
          onChange={(e) =>
            onChange({ ...value, intensity: e.target.value as VisualizerConfig["intensity"] })
          }
        >
          {VisualizerIntensity.options.map((i) => (
            <option key={i} value={i}>
              {INTENSITY_LABELS[i] ?? i}
            </option>
          ))}
        </Select>
      </div>

      <Field label="Palette" hint="Four colors drive the reactive visuals in-game.">
        <div className="viz-picker__palette">
          {PALETTE_KEYS.map((key) => (
            <label key={key} className="viz-swatch">
              <input
                type="color"
                aria-label={`${key} color`}
                value={value.palette[key]}
                onChange={(e) =>
                  onChange({ ...value, palette: { ...value.palette, [key]: e.target.value } })
                }
              />
              <span className="viz-swatch__name">{key}</span>
            </label>
          ))}
        </div>
      </Field>
    </div>
  );
}
