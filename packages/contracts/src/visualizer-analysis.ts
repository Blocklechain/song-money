/**
 * SHARED VISUALIZER DRIVE CONTRACT (SPEC §7, Phase 5). The ten visualizers are
 * modular Godot scenes, but every one of them is driven by the SAME audio
 * analysis inputs so they are interchangeable and consistent. This file is the
 * single source of truth for (a) that per-frame input frame and (b) the
 * reduced-effects / accessibility contract every visualizer MUST honour.
 *
 * The values are produced ON DEVICE (SPEC §20 "no analysis on device" refers to
 * CHART generation; the visualizer reads the live `AudioEffectSpectrumAnalyzer`
 * on the gameplay bus — it never re-analyzes or re-charts). This contract is
 * mirrored by the GDScript `VisualizerFrame` / `VisualizerSettings` data classes
 * so backend-selected config and the live drive frame share field names.
 *
 * It exists in the backend contracts package purely as the shared shape the
 * nine visualizer build agents implement against; no API endpoint consumes it.
 *
 * Additive: redefines nothing (composes the existing `visualizer.ts` enums).
 */
import { z } from "zod";
import { VisualizerIntensity, VisualizerMode, VisualizerPalette } from "./visualizer.js";

/**
 * One frame of normalized audio-analysis drive (SPEC §7 inputs). All band
 * energies and amplitude are normalized 0..1 (smoothed, device-calibrated) so a
 * visualizer renders identically regardless of track loudness. `beat` is a
 * decaying 0..1 pulse that spikes to 1 on a detected beat; `transient` is a
 * 0..1 onset/attack intensity for sharp hits. Driven at render rate but derived
 * from the authoritative audio clock, NEVER from frame timing (SPEC §5), so a
 * frame drop cannot desync the visuals from the music.
 */
export const VisualizerAudioFrame = z.object({
  bass: z.number().min(0).max(1),
  mid: z.number().min(0).max(1),
  treble: z.number().min(0).max(1),
  amplitude: z.number().min(0).max(1),
  beat: z.number().min(0).max(1),
  transient: z.number().min(0).max(1),
  /** Song-time of this frame in ms (authoritative conductor clock, SPEC §5). */
  t_ms: z.number().int(),
});
export type VisualizerAudioFrame = z.infer<typeof VisualizerAudioFrame>;

/**
 * Accessibility / low-power settings EVERY visualizer must respect (SPEC §7,
 * §3 "avoid excessive shake/flash", SPEC Phase-5 accessibility). These are
 * player-side (stored in `GameConfig`, not artist-side), and they override the
 * artist's chosen intensity downward — never upward — so no song can force
 * stronger effects than a player has allowed.
 *
 *  - `reduced_effects`    — master low-power/simplified switch (caps particle
 *                           counts, disables bloom/trails/heavy shaders).
 *  - `reduced_motion`     — motion-sensitivity: no full-screen shake, parallax
 *                           sweeps, rotation or zoom pulses (SPEC §3).
 *  - `no_flash`           — photosensitivity: clamp brightness delta per frame,
 *                           no strobe/full-screen flashes.
 *  - `max_intensity`      — hard ceiling on the effective intensity preset; the
 *                           effective intensity is min(artist, player ceiling).
 *  - `gameplay_dim`       — 0..1 opacity ceiling for the visualizer BEHIND the
 *                           playfield so notes stay readable (SPEC §7 "never
 *                           interfere with gameplay readability").
 */
export const VisualizerSettings = z.object({
  reduced_effects: z.boolean().default(false),
  reduced_motion: z.boolean().default(false),
  no_flash: z.boolean().default(false),
  max_intensity: VisualizerIntensity.default("intense"),
  gameplay_dim: z.number().min(0).max(1).default(0.6),
});
export type VisualizerSettings = z.infer<typeof VisualizerSettings>;

/** Intensity presets in increasing order (for the player ceiling clamp). */
export const VISUALIZER_INTENSITY_ORDER = VisualizerIntensity.options;

/**
 * The effective intensity a visualizer renders at: the artist's choice clamped
 * DOWN by the player's ceiling (never up). Pure + deterministic so the client
 * and any preview tooling agree.
 */
export function effectiveIntensity(
  artist: z.infer<typeof VisualizerIntensity>,
  settings: Pick<VisualizerSettings, "reduced_effects" | "max_intensity">,
): z.infer<typeof VisualizerIntensity> {
  const order = VISUALIZER_INTENSITY_ORDER;
  const ceilingIdx = settings.reduced_effects ? 0 : order.indexOf(settings.max_intensity);
  const artistIdx = order.indexOf(artist);
  return order[Math.min(artistIdx, ceilingIdx)]!;
}

/** The full per-song visualizer drive config handed to a visualizer scene. */
export const VisualizerRuntimeConfig = z.object({
  mode: VisualizerMode,
  palette: VisualizerPalette,
  intensity: VisualizerIntensity,
  settings: VisualizerSettings,
});
export type VisualizerRuntimeConfig = z.infer<typeof VisualizerRuntimeConfig>;
