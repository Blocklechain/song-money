# VisualizerRuntimeConfig — the full per-song config handed to a visualizer
# scene, the Godot mirror of `packages/contracts/src/visualizer-analysis.ts`
# VisualizerRuntimeConfig. It bundles the ARTIST choices (mode + palette +
# intensity, from the catalog's per-song VisualizerConfig) with the PLAYER
# accessibility/perf settings (VisualizerSettings, from user://).
#
# This is the single object `Visualizer.configure()` takes, so every mode reads
# its palette/intensity/accessibility inputs the same way. The effective
# intensity a mode renders at is always the artist choice clamped DOWN by the
# player's ceiling (see `effective_intensity`) — a song can never force stronger
# effects than a player allows (SPEC §7).
class_name VisualizerRuntimeConfig
extends RefCounted

var mode: String = VisualizerMode.DEFAULT
var palette: VisualizerPalette = VisualizerPalette.default()
var intensity: String = VisualizerSettings.DEFAULT_INTENSITY   # artist's choice
var settings: VisualizerSettings = VisualizerSettings.new()    # player's ceiling

# The effective (clamped) intensity this config renders at.
func effective_intensity() -> String:
	return settings.effective_intensity(intensity)

func intensity_scale() -> float:
	return settings.intensity_scale(intensity)

# Build from the per-song artist config dict the catalog stores
# (`{mode, intensity, palette:{primary,secondary,accent,background}}`) plus the
# player's shared accessibility/perf settings. Missing/invalid artist values
# degrade to brand defaults (SPEC §7 "Default = Bars").
static func from_song(song_config: Dictionary, player_settings: VisualizerSettings = null) -> VisualizerRuntimeConfig:
	var c := VisualizerRuntimeConfig.new()
	c.mode = VisualizerMode.normalize(DtoUtil.s(song_config, "mode", VisualizerMode.DEFAULT))
	c.intensity = DtoUtil.s(song_config, "intensity", VisualizerSettings.DEFAULT_INTENSITY)
	if not VisualizerSettings.INTENSITY_ORDER.has(c.intensity):
		c.intensity = VisualizerSettings.DEFAULT_INTENSITY
	c.palette = VisualizerPalette.from_dict(DtoUtil.obj(song_config, "palette"))
	c.settings = player_settings if player_settings != null else VisualizerSettings.load_shared()
	return c

# The brand-default config (bars + brand palette + standard intensity), clamped
# by whatever player settings are supplied (or the shared ones).
static func brand_default(player_settings: VisualizerSettings = null) -> VisualizerRuntimeConfig:
	var c := VisualizerRuntimeConfig.new()
	c.settings = player_settings if player_settings != null else VisualizerSettings.load_shared()
	return c
