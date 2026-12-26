# AccessibilityStore — the player-side accessibility / performance controller the
# accessibility settings screen drives (SPEC §7 accessibility + low-power, §2/§3
# readability). Phase 5, palette-accessibility slice.
#
# It owns two persisted pieces and keeps them in step:
#
#   1. the shared VisualizerSettings (reduced_effects, reduced_motion, no_flash,
#      max_intensity, gameplay_dim, perf_tier) — the contract every visualizer
#      reads via VisualizerSettings.load_shared(). We persist through the
#      framework's own save_shared(); we do NOT redefine or edit that class.
#   2. a small set of COLOR accessibility prefs the shared contract has no field
#      for (colorblind-safe mode + high-contrast) — persisted to our OWN file and
#      applied to a palette via PaletteAccessibility.
#
# commit() writes both files AND nudges CalibrationStore so its
# `calibration_changed` broadcast makes every LIVE visualizer re-read the shared
# settings immediately (the base Visualizer / VisualizerHost both reload
# VisualizerSettings.load_shared() on that signal) — so a change propagates
# without a restart, using only existing public autoload API.
class_name AccessibilityStore
extends RefCounted

const PREFS_PATH := "user://accessibility_prefs.json"

# UI-level perf choice. "auto" resolves to the auto-detected device tier (medium
# until real on-device detection lands — see README); "low"/"high" force a tier.
const PERF_AUTO := "auto"
const PERF_CHOICES := [PERF_AUTO, VisualizerSettings.PERF_LOW, VisualizerSettings.PERF_HIGH]
# The tier "auto" maps to until device detection is wired (honest placeholder).
const AUTO_RESOLVED_TIER := VisualizerSettings.PERF_MEDIUM

var settings: VisualizerSettings = VisualizerSettings.new()
var colorblind_mode: String = PaletteAccessibility.DEFAULT_CB_MODE
var high_contrast: bool = false
var _perf_auto: bool = true

# --- Difficulty assist (SPEC §9) -------------------------------------------
# How forgiving CASUAL play is. "adaptive" (default) lets AdaptiveDifficulty pick
# the JudgmentWindows tier from the player's tracked skill; the named choices pin
# a fixed tier. Ranked play ignores this (it is always Strict). `skill` is the
# rolling [0,1] estimate AdaptiveDifficulty maintains across attempts.
const ASSIST_ADAPTIVE := "adaptive"
const ASSIST_CHOICES := [ASSIST_ADAPTIVE, "strict", "normal", "relaxed", "easy", "beginner"]
const _ASSIST_LEVEL := {"strict": 0, "normal": 1, "relaxed": 2, "easy": 3, "beginner": 4}

var assist_pref: String = ASSIST_ADAPTIVE
var skill: float = AdaptiveDifficulty.DEFAULT_SKILL

func _init() -> void:
	reload()

# Load both the shared settings and the extra color prefs from user://.
func reload() -> void:
	settings = VisualizerSettings.load_shared()
	colorblind_mode = PaletteAccessibility.DEFAULT_CB_MODE
	high_contrast = false
	_perf_auto = true
	assist_pref = ASSIST_ADAPTIVE
	skill = AdaptiveDifficulty.DEFAULT_SKILL
	if FileAccess.file_exists(PREFS_PATH):
		var text := FileAccess.get_file_as_string(PREFS_PATH)
		if not text.is_empty():
			var parsed = JSON.parse_string(text)
			if parsed is Dictionary:
				colorblind_mode = PaletteAccessibility.normalize_cb_mode(
					DtoUtil.s(parsed, "colorblind_mode", colorblind_mode))
				high_contrast = DtoUtil.b(parsed, "high_contrast", high_contrast)
				_perf_auto = DtoUtil.b(parsed, "perf_auto", _perf_auto)
				set_assist_pref(DtoUtil.s(parsed, "assist_pref", assist_pref))
				skill = clampf(DtoUtil.f(parsed, "skill", skill), 0.0, 1.0)

# --- setters (in-memory; call commit() to persist + propagate) -------------

func set_reduced_effects(v: bool) -> void:
	settings.reduced_effects = v

func set_reduced_motion(v: bool) -> void:
	settings.reduced_motion = v

func set_no_flash(v: bool) -> void:
	settings.no_flash = v

func set_max_intensity(v: String) -> void:
	if VisualizerSettings.INTENSITY_ORDER.has(v):
		settings.max_intensity = v

func set_gameplay_dim(v: float) -> void:
	settings.gameplay_dim = clampf(v, 0.0, 1.0)

func set_colorblind_mode(v: String) -> void:
	colorblind_mode = PaletteAccessibility.normalize_cb_mode(v)

func set_high_contrast(v: bool) -> void:
	high_contrast = v

# Set the casual difficulty-assist preference ("adaptive" or a named tier).
func set_assist_pref(v: String) -> void:
	assist_pref = v if ASSIST_CHOICES.has(v) else ASSIST_ADAPTIVE

# The JudgmentWindows assist level (0..4) casual play should use right now:
# the adaptive recommendation from tracked skill, or the pinned named tier.
func resolved_assist_level() -> int:
	if assist_pref == ASSIST_ADAPTIVE:
		return AdaptiveDifficulty.recommend_assist(skill)
	return _ASSIST_LEVEL.get(assist_pref, 1)

# Fold a finished attempt's results into the rolling skill estimate (in-memory;
# call commit() to persist). Only CASUAL attempts should update skill.
func record_attempt(accuracy: float, full_combo: bool, grade: String) -> void:
	skill = AdaptiveDifficulty.updated_skill(skill, accuracy, full_combo, grade)

# The chart difficulty adaptive play would pick for this player.
func recommended_difficulty() -> String:
	return AdaptiveDifficulty.recommend_difficulty(skill)

# The UI perf choice (auto/low/high). "auto" records the auto flag and resolves to
# the auto tier; low/high force that tier.
func set_perf_choice(choice: String) -> void:
	match choice:
		PERF_AUTO:
			_perf_auto = true
			settings.perf_tier = AUTO_RESOLVED_TIER
		VisualizerSettings.PERF_LOW:
			_perf_auto = false
			settings.perf_tier = VisualizerSettings.PERF_LOW
		VisualizerSettings.PERF_HIGH:
			_perf_auto = false
			settings.perf_tier = VisualizerSettings.PERF_HIGH
		_:
			_perf_auto = true
			settings.perf_tier = AUTO_RESOLVED_TIER

# The current UI perf choice (auto/low/high) reflecting the auto flag + tier.
func perf_choice() -> String:
	if _perf_auto:
		return PERF_AUTO
	return settings.perf_tier if settings.perf_tier != VisualizerSettings.PERF_MEDIUM else PERF_AUTO

# --- derived (pure) --------------------------------------------------------

# The palette a visualizer should actually show for this player: the artist
# palette run through the player's colorblind / high-contrast prefs.
func effective_palette(artist: VisualizerPalette) -> VisualizerPalette:
	return PaletteAccessibility.apply(artist, colorblind_mode, high_contrast)

# True when any color accessibility aid is active.
func has_color_aid() -> bool:
	return colorblind_mode != PaletteAccessibility.MODE_NONE or high_contrast

# --- persistence + propagation ---------------------------------------------

func _prefs_to_dict() -> Dictionary:
	return {
		"colorblind_mode": colorblind_mode,
		"high_contrast": high_contrast,
		"perf_auto": _perf_auto,
		"assist_pref": assist_pref,
		"skill": skill,
	}

# Write both files and push the change to every live visualizer. Returns true
# when the shared settings persisted.
func commit() -> bool:
	settings.clamp_values()
	var ok := settings.save_shared()
	var f := FileAccess.open(PREFS_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_prefs_to_dict(), "\t"))
		f.close()
	else:
		push_warning("AccessibilityStore: cannot write %s" % PREFS_PATH)
	_propagate()
	return ok

# Reset accessibility to defaults and persist.
func reset() -> void:
	settings = VisualizerSettings.defaults()
	colorblind_mode = PaletteAccessibility.DEFAULT_CB_MODE
	high_contrast = false
	_perf_auto = true
	assist_pref = ASSIST_ADAPTIVE
	skill = AdaptiveDifficulty.DEFAULT_SKILL
	settings.perf_tier = AUTO_RESOLVED_TIER
	commit()

# Nudge CalibrationStore so its calibration_changed broadcast makes live
# visualizers reload VisualizerSettings.load_shared() (the base Visualizer /
# VisualizerHost both re-read the shared file on that signal). This also keeps the
# Phase-2 single reduced-effects toggle in sync with the richer settings. A no-op
# in isolated unit tests where the autoload is not present.
func _propagate() -> void:
	var store := _calibration_store()
	# Guard on a live config: the autoload exists but its GameConfig is only built
	# in its _ready, which has not run in a headless --script test harness.
	if store != null and store.has_method("set_reduced_effects") and store.get("config") != null:
		store.set_reduced_effects(settings.reduced_effects)

static func _calibration_store() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null(^"CalibrationStore")
	return null
