/**
 * Reactive visualizer contracts (SPEC §7). Ten modes, an artist-chosen palette,
 * and an intensity preset. Default mode is `bars`.
 */
import { z } from "zod";

/** The ten visualizer modes (SPEC §7, in catalog order). */
export const VisualizerMode = z.enum([
  "bars", // 1 (default)
  "waveform", // 2
  "radial", // 3
  "particles", // 4
  "tunnel", // 5
  "starfield", // 6
  "liquid", // 7
  "pulsegrid", // 8
  "terrain", // 9
  "nebula", // 10
]);
export type VisualizerMode = z.infer<typeof VisualizerMode>;

export const DEFAULT_VISUALIZER_MODE: VisualizerMode = "bars";

/** Intensity preset for reduced-effects / accessibility (SPEC §7). */
export const VisualizerIntensity = z.enum(["subtle", "standard", "intense"]);
export type VisualizerIntensity = z.infer<typeof VisualizerIntensity>;

export const DEFAULT_VISUALIZER_INTENSITY: VisualizerIntensity = "standard";

/** `#rrggbb` hex color. */
export const HexColor = z.string().regex(/^#[0-9a-fA-F]{6}$/, "expected #rrggbb hex color");
export type HexColor = z.infer<typeof HexColor>;

/** Artist-customizable palette (SPEC §7). */
export const VisualizerPalette = z.object({
  primary: HexColor,
  secondary: HexColor,
  accent: HexColor,
  background: HexColor,
});
export type VisualizerPalette = z.infer<typeof VisualizerPalette>;

/** Full per-song visualizer configuration. */
export const VisualizerConfig = z.object({
  mode: VisualizerMode.default(DEFAULT_VISUALIZER_MODE),
  palette: VisualizerPalette,
  intensity: VisualizerIntensity.default(DEFAULT_VISUALIZER_INTENSITY),
});
export type VisualizerConfig = z.infer<typeof VisualizerConfig>;

/** Brand-aligned default palette (SPEC §3: midnight + electric violet/cyan/magenta). */
export const DEFAULT_VISUALIZER_PALETTE: VisualizerPalette = {
  primary: "#7c3aed",
  secondary: "#06b6d4",
  accent: "#ec4899",
  background: "#05060f",
};
