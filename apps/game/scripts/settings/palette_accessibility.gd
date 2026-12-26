# PaletteAccessibility — PURE color-accessibility helpers for the visualizer
# palette (SPEC §7 "reduced-effects settings for … motion-sensitive users",
# SPEC §2/§3 readability/contrast). Phase 5, palette-accessibility slice.
#
# Two player-side accessibility aids that act on a VisualizerPalette WITHOUT
# touching the shared VisualizerSettings contract (which is lead-owned and has no
# color fields):
#
#   * colorblind-safe mode — swaps the artist's primary/secondary/accent for a
#     mutually-distinguishable set (the Okabe–Ito / Wong CVD-safe palette, chosen
#     so the three reactive colors stay separable under protanopia / deuteranopia
#     / tritanopia). The artist background is kept so the song keeps its mood.
#   * high-contrast — lifts each foreground color until it clears a WCAG-style
#     contrast ratio against the background, so bars/particles read on any device.
#
# Everything here is a PURE static function (no tree, no AudioServer, no I/O) so
# the whole aid is unit-tested headless (SPEC §23). The live application point is
# `AccessibilityStore.effective_palette()`, which the palette picker + the
# accessibility preview call; wiring the same transform into the gameplay host is
# a cross-cutting integration step (see scripts/settings/README.md).
class_name PaletteAccessibility
extends RefCounted

# Colorblind (CVD) modes the player can pick.
const MODE_NONE := "none"
const MODE_PROTANOPIA := "protanopia"
const MODE_DEUTERANOPIA := "deuteranopia"
const MODE_TRITANOPIA := "tritanopia"
const CB_MODES := [MODE_NONE, MODE_PROTANOPIA, MODE_DEUTERANOPIA, MODE_TRITANOPIA]
const DEFAULT_CB_MODE := MODE_NONE

# Target contrast ratio for high-contrast mode (WCAG AA large-text / graphics).
const HIGH_CONTRAST_RATIO := 3.0
# Bounded refinement steps for the contrast lift (keeps the transform pure/finite).
const _CONTRAST_STEPS := 24

# --- Okabe–Ito / Wong CVD-safe palette -------------------------------------
# These eight were selected to stay distinguishable across the common CVD types.
# We use the blue / vermillion / yellow trio for the three reactive roles because
# they separate under all three simulations below.
const _SAFE_BLUE := "#0072b2"
const _SAFE_VERMILLION := "#d55e00"
const _SAFE_YELLOW := "#f0e442"

static func is_cb_mode(mode: String) -> bool:
	return CB_MODES.has(mode)

static func normalize_cb_mode(mode: String) -> String:
	return mode if CB_MODES.has(mode) else DEFAULT_CB_MODE

# The CVD-safe foreground trio (primary/secondary/accent) for any active CVD mode.
# The same safe trio works for all three simulated deficiencies, so the mode only
# needs to be "on" — the player does not have to self-diagnose a specific type.
static func safe_colors() -> Dictionary:
	return {
		"primary": Color(_SAFE_BLUE),
		"secondary": Color(_SAFE_VERMILLION),
		"accent": Color(_SAFE_YELLOW),
	}

# Apply the player's palette accessibility preferences to an artist palette and
# return a NEW palette (the input is never mutated). Pure + deterministic.
static func apply(palette: VisualizerPalette, cb_mode: String, high_contrast: bool) -> VisualizerPalette:
	var out := VisualizerPalette.new()
	out.primary = palette.primary
	out.secondary = palette.secondary
	out.accent = palette.accent
	out.background = palette.background

	if normalize_cb_mode(cb_mode) != MODE_NONE:
		var safe := safe_colors()
		out.primary = safe["primary"]
		out.secondary = safe["secondary"]
		out.accent = safe["accent"]
		# Keep the artist's background (mood) but guarantee it is dark enough that
		# the bright safe trio reads over it.
		out.background = _darken_background(out.background)

	if high_contrast:
		out.primary = ensure_contrast(out.primary, out.background, HIGH_CONTRAST_RATIO)
		out.secondary = ensure_contrast(out.secondary, out.background, HIGH_CONTRAST_RATIO)
		out.accent = ensure_contrast(out.accent, out.background, HIGH_CONTRAST_RATIO)

	return out

# ===========================================================================
# WCAG contrast (pure)
# ===========================================================================

# Relative luminance of an sRGB color (WCAG 2.x definition).
static func relative_luminance(c: Color) -> float:
	var r := _linearize(c.r)
	var g := _linearize(c.g)
	var b := _linearize(c.b)
	return 0.2126 * r + 0.7152 * g + 0.0722 * b

# WCAG contrast ratio between two colors, in [1, 21].
static func contrast_ratio(a: Color, b: Color) -> float:
	var la := relative_luminance(a)
	var lb := relative_luminance(b)
	var hi := maxf(la, lb)
	var lo := minf(la, lb)
	return (hi + 0.05) / (lo + 0.05)

# Lift `fg` toward white (dark bg) or black (light bg) until it meets `target`
# contrast against `bg`, within a bounded number of steps. Returns `fg` unchanged
# when it already passes. Pure + monotonic.
static func ensure_contrast(fg: Color, bg: Color, target: float) -> Color:
	if contrast_ratio(fg, bg) >= target:
		return fg
	var toward := Color(1, 1, 1) if relative_luminance(bg) < 0.5 else Color(0, 0, 0)
	var best := fg
	for i in _CONTRAST_STEPS:
		var t := float(i + 1) / float(_CONTRAST_STEPS)
		var cand := fg.lerp(toward, t)
		cand.a = fg.a
		best = cand
		if contrast_ratio(cand, bg) >= target:
			break
	return best

# ===========================================================================
# CVD simulation (pure) — used by tests to PROVE the safe trio stays separable.
# Documented linear approximations (the classic Vienot/Brettel-style matrices);
# good enough to verify distinguishability, not a clinical model.
# ===========================================================================

const _SIM := {
	MODE_PROTANOPIA: [
		0.567, 0.433, 0.000,
		0.558, 0.442, 0.000,
		0.000, 0.242, 0.758,
	],
	MODE_DEUTERANOPIA: [
		0.625, 0.375, 0.000,
		0.700, 0.300, 0.000,
		0.000, 0.300, 0.700,
	],
	MODE_TRITANOPIA: [
		0.950, 0.050, 0.000,
		0.000, 0.433, 0.567,
		0.000, 0.475, 0.525,
	],
}

# Simulate how `c` appears under a CVD `mode` (MODE_NONE returns `c`).
static func simulate(c: Color, mode: String) -> Color:
	if not _SIM.has(mode):
		return c
	var m: Array = _SIM[mode]
	var r := clampf(m[0] * c.r + m[1] * c.g + m[2] * c.b, 0.0, 1.0)
	var g := clampf(m[3] * c.r + m[4] * c.g + m[5] * c.b, 0.0, 1.0)
	var b := clampf(m[6] * c.r + m[7] * c.g + m[8] * c.b, 0.0, 1.0)
	return Color(r, g, b, c.a)

# A 0..1 perceptual-ish distance between two colors AS SEEN under `mode` (just the
# RGB euclidean distance of the simulated colors / sqrt(3)).
static func simulated_distance(a: Color, b: Color, mode: String) -> float:
	var sa := simulate(a, mode)
	var sb := simulate(b, mode)
	var dr := sa.r - sb.r
	var dg := sa.g - sb.g
	var db := sa.b - sb.b
	return sqrt(dr * dr + dg * dg + db * db) / sqrt(3.0)

# ===========================================================================
# internals
# ===========================================================================

static func _linearize(channel: float) -> float:
	var c := clampf(channel, 0.0, 1.0)
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)

# Push a background toward midnight if it is too light for the bright safe trio.
static func _darken_background(bg: Color) -> Color:
	if relative_luminance(bg) <= 0.12:
		return bg
	var out := bg.lerp(Color("05060f"), 0.6)
	out.a = bg.a
	return out
