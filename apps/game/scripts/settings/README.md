# apps/game/scripts/settings — Palette customization, accessibility & performance

Phase 5 (Progression & Visualizers), **palette-accessibility** slice (SPEC §7, §2/§3).
Everything an artist uses to pick a visualizer palette and a player uses to make
the visualizers comfortable and cheap on their device. Built ON the shared
visualizer framework in `scripts/visualizer/` — this folder never redefines a
framework shape (`VisualizerMode`, `VisualizerPalette`, `VisualizerSettings`,
`VisualizerRuntimeConfig`) or a contract; it composes them.

## Files

| File | Role |
|---|---|
| `visualizer_default_store.gd` (`VisualizerDefaultStore`) | Persists the ARTIST default `VisualizerConfig` (`{mode, palette, intensity}`, on-wire hex) to `user://visualizer_default_config.json`; palette↔dict helpers; builds a runtime config via the framework. |
| `accessibility_store.gd` (`AccessibilityStore`) | The PLAYER settings controller. Owns the shared `VisualizerSettings` + the two color aids; `commit()` persists and propagates live. |
| `palette_accessibility.gd` (`PaletteAccessibility`) | PURE color math: WCAG contrast ratio + high-contrast lift, colorblind-safe (Okabe–Ito) trio + CVD simulation used to prove separability. |
| `visualizer_preview_driver.gd` (`VisualizerPreviewDriver`) | PURE synthetic `VisualizerFrame` generator so the settings previews react without a song playing. |
| `../../scenes/settings/palette_picker.{gd,tscn}` | Artist palette picker + live preview. |
| `../../scenes/settings/accessibility_settings.{gd,tscn}` | Player accessibility & performance screen + live preview. |
| `../../scenes/settings/settings_hub.{gd,tscn}` | Self-contained menu linking the two. |

## How a setting reaches a running visualizer

Player settings live in the framework's own `user://visualizer_settings.json`
(the file every `Visualizer` reads via `VisualizerSettings.load_shared()`). When
the accessibility screen changes one, `AccessibilityStore.commit()`:

1. writes `VisualizerSettings` to that shared file, plus the color aids to
   `user://accessibility_prefs.json`;
2. calls `CalibrationStore.set_reduced_effects(...)` — an existing public
   autoload method whose `SignalBus.calibration_changed` broadcast makes **every
   live `Visualizer` / `VisualizerHost` re-read the whole shared settings file**
   (`_on_calibration_changed` → `load_shared()`), so the change applies with no
   restart. This also keeps the Phase-2 single reduced-effects toggle in sync.

## perf_tier — how each visualizer should honor it

`perf_tier` ∈ `low | medium | high` (the UI exposes **Auto / Low / High**; Auto
resolves to `medium` until real on-device detection lands — see "Open" below).
It feeds the framework's `VisualizerSettings.detail_scale()` → a 0..1 multiplier
every mode multiplies its full element budget by:

- `reduced_effects` → `0.35`
- `low` → `0.4`, `medium` → `0.7`, `high` → `1.0`

Each of the ten modes MUST size its per-frame work by `detail_scale()` (the base
`Visualizer` exposes it): particle counts, grid/segment counts, trail lengths,
star counts, iteration depth. The reference `bars` mode already does this via
`is_reduced()` (band density) — richer modes should multiply their count by
`detail_scale()` so `low` is genuinely cheaper, not just visually lighter. Modes
must also honor `is_motion_reduced()` (no shake/parallax/rotation/zoom) and
`is_no_flash()` (no strobe / clamp per-frame brightness), and never exceed
`gameplay_dim()` opacity.

## Color accessibility (colorblind / high-contrast)

The shared `VisualizerSettings` contract has no color fields (it is lead-owned),
so the colorblind-safe mode + high-contrast live in this folder's prefs and are
applied to a palette by `PaletteAccessibility.apply(palette, cb_mode, high_contrast)`
→ `AccessibilityStore.effective_palette(artist)`. The settings/preview screens
call this directly, so what the player sees in the preview is what they get.

## Open / cross-cutting (honest gate)

- **Live gameplay color aid.** Applying `effective_palette()` to the *gameplay*
  visualizer needs a one-line hook in the gameplay host when it builds the
  per-song runtime config (`VisualizerHost` is lead-owned, not in this folder) —
  tracked as a rootLevelNeed. The preview path is fully wired here.
- **GameFlow SETTINGS nav.** Reaching these screens from the app shell needs a
  `SETTINGS` state + view slot in the lead-owned `game_flow.gd` / `project.godot`.
  The screens work standalone and via `SettingsHub` meanwhile.
- **perf_tier Auto detection.** Mapping Auto → a measured device tier (GPU /
  thermal) is an on-device step; Auto = `medium` is the placeholder.
- **Subjective polish & per-device perf/motion/flash comfort** remain a human +
  device gate (SPEC §21/§23) — not provable headlessly.
