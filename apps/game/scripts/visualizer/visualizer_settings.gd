# VisualizerSettings — the PLAYER-side accessibility / low-power config every
# visualizer MUST respect (SPEC §7 accessibility, SPEC §3 "avoid excessive
# shake/flash", SPEC Phase-5 perf), the Godot mirror of
# `packages/contracts/src/visualizer-analysis.ts` VisualizerSettings plus a
# device `perf_tier`.
#
# These are PLAYER settings (not artist-side): they override the artist's chosen
# intensity DOWNWARD, never upward, so no song can force stronger effects than a
# player has allowed. They are persisted to `user://visualizer_settings.json`
# (its OWN file — this Phase-5 config deliberately does not mutate the Phase-2
# lead-owned GameConfig), and read by every visualizer through `load_shared()`.
#
# Field meanings (mirror the contract):
#   reduced_effects — master low-power/simplified switch (caps particle counts,
#                     disables bloom/trails/heavy shaders). Also forces the
#                     effective intensity to the lowest preset.
#   reduced_motion  — motion-sensitivity: no full-screen shake, parallax sweeps,
#                     rotation or zoom pulses (SPEC §3).
#   no_flash        — photosensitivity: clamp per-frame brightness delta, no
#                     strobe / full-screen flashes.
#   max_intensity   — hard ceiling on the effective intensity preset.
#   gameplay_dim    — 0..1 opacity ceiling for the visualizer BEHIND the
#                     playfield so notes stay readable (SPEC §7).
#   perf_tier       — device performance budget ("low"/"medium"/"high"); a mode
#                     scales particle/segment counts to it. "low" implies the
#                     reduced-effects caps even when reduced_effects is off.
class_name VisualizerSettings
extends RefCounted

const SAVE_PATH := "user://visualizer_settings.json"

# Intensity presets in INCREASING order (for the player-ceiling clamp). Mirrors
# contracts VISUALIZER_INTENSITY_ORDER / VisualizerIntensity.
const INTENSITY_SUBTLE := "subtle"
const INTENSITY_STANDARD := "standard"
const INTENSITY_INTENSE := "intense"
const INTENSITY_ORDER := [INTENSITY_SUBTLE, INTENSITY_STANDARD, INTENSITY_INTENSE]
const DEFAULT_INTENSITY := INTENSITY_STANDARD

# Device performance tiers (lowest → highest).
const PERF_LOW := "low"
const PERF_MEDIUM := "medium"
const PERF_HIGH := "high"
const PERF_TIERS := [PERF_LOW, PERF_MEDIUM, PERF_HIGH]
const DEFAULT_PERF_TIER := PERF_MEDIUM

var reduced_effects: bool = false
var reduced_motion: bool = false
var no_flash: bool = false
var max_intensity: String = INTENSITY_INTENSE
var gameplay_dim: float = 0.6
var perf_tier: String = DEFAULT_PERF_TIER

func clamp_values() -> void:
	if not INTENSITY_ORDER.has(max_intensity):
		max_intensity = INTENSITY_INTENSE
	if not PERF_TIERS.has(perf_tier):
		perf_tier = DEFAULT_PERF_TIER
	gameplay_dim = clampf(gameplay_dim, 0.0, 1.0)

# True when effects should run in their cheapest/simplest form: either the
# explicit reduced_effects switch or the lowest device tier (SPEC §7 low-power).
func is_low_power() -> bool:
	return reduced_effects or perf_tier == PERF_LOW

# The intensity a visualizer actually renders at: the artist's choice clamped
# DOWN by the player's ceiling (never up). PURE + deterministic so client and any
# preview tooling agree — mirrors contracts effectiveIntensity().
func effective_intensity(artist: String) -> String:
	var ceiling_idx := 0 if reduced_effects else INTENSITY_ORDER.find(max_intensity)
	if ceiling_idx < 0:
		ceiling_idx = INTENSITY_ORDER.size() - 1
	var artist_idx := INTENSITY_ORDER.find(artist)
	if artist_idx < 0:
		artist_idx = INTENSITY_ORDER.find(DEFAULT_INTENSITY)
	return INTENSITY_ORDER[min(artist_idx, ceiling_idx)]

# A 0..1 scalar for the effective intensity, for modes that scale a single
# amplitude (subtle 0.55 / standard 1.0 / intense 1.4, then low-power trims it).
func intensity_scale(artist: String) -> float:
	var scale := 1.0
	match effective_intensity(artist):
		INTENSITY_SUBTLE: scale = 0.55
		INTENSITY_STANDARD: scale = 1.0
		INTENSITY_INTENSE: scale = 1.4
	if is_low_power():
		scale = minf(scale, 0.7)
	return scale

# A 0..1 element-budget multiplier a mode multiplies its full particle/segment
# count by, so one knob caps work on weak devices (SPEC §20 perf).
func detail_scale() -> float:
	if reduced_effects:
		return 0.35
	match perf_tier:
		PERF_LOW: return 0.4
		PERF_HIGH: return 1.0
		_: return 0.7

func to_dict() -> Dictionary:
	return {
		"reduced_effects": reduced_effects,
		"reduced_motion": reduced_motion,
		"no_flash": no_flash,
		"max_intensity": max_intensity,
		"gameplay_dim": gameplay_dim,
		"perf_tier": perf_tier,
	}

func apply_dict(d: Dictionary) -> void:
	reduced_effects = DtoUtil.b(d, "reduced_effects", reduced_effects)
	reduced_motion = DtoUtil.b(d, "reduced_motion", reduced_motion)
	no_flash = DtoUtil.b(d, "no_flash", no_flash)
	max_intensity = DtoUtil.s(d, "max_intensity", max_intensity)
	gameplay_dim = DtoUtil.f(d, "gameplay_dim", gameplay_dim)
	perf_tier = DtoUtil.s(d, "perf_tier", perf_tier)
	clamp_values()

static func from_dict(d: Dictionary) -> VisualizerSettings:
	var s := VisualizerSettings.new()
	s.apply_dict(d)
	return s

static func defaults() -> VisualizerSettings:
	var s := VisualizerSettings.new()
	# Seed reduced_effects from the Phase-2 GameConfig (CalibrationStore) so the
	# long-standing single reduced-effects toggle keeps driving the visualizers
	# until a player touches the richer Phase-5 settings. Tree-safe read; a no-op
	# in isolated unit tests where no autoload exists.
	var store := _calibration_store()
	if store != null and store.config != null:
		s.reduced_effects = bool(store.config.reduced_effects)
	return s

# Load the shared player settings from user:// (defaults when absent/corrupt).
static func load_shared() -> VisualizerSettings:
	var s := defaults()
	if FileAccess.file_exists(SAVE_PATH):
		var text := FileAccess.get_file_as_string(SAVE_PATH)
		if not text.is_empty():
			var parsed = JSON.parse_string(text)
			if parsed is Dictionary:
				s.apply_dict(parsed)
	return s

# Persist the shared player settings to user://. Returns true on success.
func save_shared() -> bool:
	clamp_values()
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_warning("VisualizerSettings: cannot write %s" % SAVE_PATH)
		return false
	f.store_string(JSON.stringify(to_dict(), "\t"))
	f.close()
	return true

# Reaches the CalibrationStore autoload without the absolute-path error from an
# out-of-tree context (mirrors CalibrationStore._signal_bus). Returns null when
# there is no autoload (fully isolated math tests).
static func _calibration_store() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and loop.root != null:
		return loop.root.get_node_or_null(^"CalibrationStore")
	return null
