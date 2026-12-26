import type { VisualizerPalette } from "@songmoney/contracts";
import styles from "./campaigns.module.css";

/**
 * A lightweight, deterministic preview of a campaign's visualizer palette (SPEC
 * §7/§11 "preview visualizer + palette before publishing"). It is a static
 * approximation for the portal — the authoritative, audio-reactive renderer is
 * the Godot visualizer framework in-game. No randomness, so it renders
 * identically in the render tests.
 */

// Fixed bar heights (%), a pleasing static silhouette — not audio data.
const HEIGHTS = [34, 58, 44, 72, 90, 66, 80, 50, 62, 40];

export function VisualizerPreview({
  palette,
  mode,
}: {
  palette: VisualizerPalette;
  mode?: string;
}) {
  return (
    <div
      className={styles.preview}
      style={{ background: palette.background }}
      role="img"
      aria-label={`Visualizer preview${mode ? ` (${mode})` : ""} with the selected palette`}
      data-testid="visualizer-preview"
    >
      {HEIGHTS.map((h, i) => {
        // Walk primary → secondary across the bars, with the accent on the peak.
        const isPeak = h === Math.max(...HEIGHTS);
        const color = isPeak
          ? palette.accent
          : i % 2 === 0
            ? palette.primary
            : palette.secondary;
        return (
          <span
            key={i}
            className={styles.previewBar}
            style={{ height: `${h}%`, background: color }}
          />
        );
      })}
    </div>
  );
}
