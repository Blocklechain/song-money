# VisualizerPalette — the artist-selectable color set for a visualizer (SPEC §7),
# mirroring `packages/contracts` VisualizerPalette (primary/secondary/accent/
# background). Phase 2 only consumes the DEFAULT (brand) palette; Phase 3 fills
# it from the per-song VisualizerConfig the catalog stores.
#
# This is a plain value object in the visualizer folder (not a shared core shape).
class_name VisualizerPalette
extends RefCounted

var primary: Color = Color("7c3aed")      # electric violet (SPEC §3)
var secondary: Color = Color("06b6d4")    # cyan
var accent: Color = Color("ec4899")       # magenta
var background: Color = Color("05060f")   # midnight

# The brand default (matches contracts DEFAULT_VISUALIZER_PALETTE).
static func default() -> VisualizerPalette:
	return VisualizerPalette.new()

# Builds a palette from a dict of `#rrggbb` strings (as the catalog stores it),
# falling back to the brand default for any missing/invalid key.
static func from_dict(data: Dictionary) -> VisualizerPalette:
	var p := VisualizerPalette.new()
	p.primary = _color(data.get("primary", ""), p.primary)
	p.secondary = _color(data.get("secondary", ""), p.secondary)
	p.accent = _color(data.get("accent", ""), p.accent)
	p.background = _color(data.get("background", ""), p.background)
	return p

static func _color(value: Variant, fallback: Color) -> Color:
	if typeof(value) == TYPE_STRING and (value as String).is_valid_html_color():
		return Color(value)
	return fallback
