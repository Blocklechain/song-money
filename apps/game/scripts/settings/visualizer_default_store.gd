# VisualizerDefaultStore — persists the ARTIST's default VisualizerConfig
# (mode + palette + intensity) the palette picker edits (SPEC §7 "artist
# customization … artists can preview visualizer + palette before publishing").
# Phase 5, palette-accessibility slice.
#
# The per-song VisualizerConfig is attached to a track by the Phase-6 campaign /
# artist-portal tools; what Phase 5 owns is the PICKER + PREVIEW + a persisted
# DEFAULT the picker opens with, so an artist can dial in a look once and reuse
# it. The stored shape is the on-wire artist config dict exactly as
# `packages/contracts` VisualizerConfig defines it —
# `{mode, palette:{primary,secondary,accent,background}, intensity}` with
# `#rrggbb` hex — so it round-trips straight into VisualizerRuntimeConfig.from_song
# and, later, into the catalog record (never redefined here).
#
# It is a plain value object (persist to its OWN file under user://); it does NOT
# touch the player-side VisualizerSettings (that is AccessibilityStore's job).
class_name VisualizerDefaultStore
extends RefCounted

const SAVE_PATH := "user://visualizer_default_config.json"

# --- palette <-> on-wire dict ----------------------------------------------

# `#rrggbb` for a Color (the catalog/contract hex form; alpha dropped).
static func hex(c: Color) -> String:
	return "#" + c.to_html(false)

# Serialize a VisualizerPalette to the contract's `{primary,…}` hex dict.
static func palette_to_dict(p: VisualizerPalette) -> Dictionary:
	return {
		"primary": hex(p.primary),
		"secondary": hex(p.secondary),
		"accent": hex(p.accent),
		"background": hex(p.background),
	}

# --- config dict construction / validation ---------------------------------

# Build a NORMALIZED artist config dict from parts. Mode + intensity are clamped
# to valid enum members (unknown → brand default), colors to `#rrggbb`.
static func make_config_dict(mode: String, palette: VisualizerPalette, intensity: String) -> Dictionary:
	var norm_intensity := intensity
	if not VisualizerSettings.INTENSITY_ORDER.has(norm_intensity):
		norm_intensity = VisualizerSettings.DEFAULT_INTENSITY
	return {
		"mode": VisualizerMode.normalize(mode),
		"palette": palette_to_dict(palette),
		"intensity": norm_intensity,
	}

# The brand-default artist config (bars + brand palette + standard intensity).
static func default_config_dict() -> Dictionary:
	return make_config_dict(
		VisualizerMode.DEFAULT,
		VisualizerPalette.default(),
		VisualizerSettings.DEFAULT_INTENSITY)

# Re-normalize an arbitrary dict into a valid artist config dict (defensive — an
# old/partial file degrades to brand defaults per field).
static func normalize_dict(d: Dictionary) -> Dictionary:
	var palette := VisualizerPalette.from_dict(DtoUtil.obj(d, "palette"))
	return make_config_dict(
		DtoUtil.s(d, "mode", VisualizerMode.DEFAULT),
		palette,
		DtoUtil.s(d, "intensity", VisualizerSettings.DEFAULT_INTENSITY))

# --- persistence -----------------------------------------------------------

# Load the saved default config dict (brand default when absent / corrupt).
static func load_config_dict() -> Dictionary:
	if FileAccess.file_exists(SAVE_PATH):
		var text := FileAccess.get_file_as_string(SAVE_PATH)
		if not text.is_empty():
			var parsed = JSON.parse_string(text)
			if parsed is Dictionary:
				return normalize_dict(parsed)
	return default_config_dict()

# Persist an artist config dict (normalized first). Returns true on success.
static func save_config_dict(d: Dictionary) -> bool:
	var normalized := normalize_dict(d)
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_warning("VisualizerDefaultStore: cannot write %s" % SAVE_PATH)
		return false
	f.store_string(JSON.stringify(normalized, "\t"))
	f.close()
	return true

# Clear the saved default (back to brand). Returns true if nothing is left.
static func clear() -> bool:
	if FileAccess.file_exists(SAVE_PATH):
		var err := DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
		if err != OK:
			# globalize may fail for user:// on some platforms; fall back to the
			# res/user DirAccess remove.
			DirAccess.open("user://").remove(SAVE_PATH.get_file())
	return not FileAccess.file_exists(SAVE_PATH)

# --- bridge to the visualizer framework ------------------------------------

# Build the runtime config a preview host consumes from an artist config dict +
# the player's accessibility settings (delegates to the framework, never
# re-implements the clamp).
static func to_runtime(config_dict: Dictionary, player_settings: VisualizerSettings = null) -> VisualizerRuntimeConfig:
	return VisualizerRuntimeConfig.from_song(config_dict, player_settings)
