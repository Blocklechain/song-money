# SmTheme — song.money Rhythm brand tokens + small style helpers (SPEC §2/§3).
#
# Deep black / midnight backgrounds; electric violet, cyan, magenta accents; bold
# type; selective glass-like panels. Shared by the Phase-3 catalog/wallet/store
# UI components so every surface reads as one system (and matches the Phase-2
# flow screens, which use the same hex values).
class_name SmTheme
extends RefCounted

# --- palette (SPEC §3 — mirrors the Phase-2 flow screens + visualizer default) --
const BG := Color("05060f")           # deep midnight
const PANEL := Color(0.08, 0.09, 0.16, 0.85)  # glass-like panel fill
const PANEL_SOLID := Color("10121f")
const VIOLET := Color("7c3aed")       # electric violet (primary)
const CYAN := Color("06b6d4")         # cyan (secondary)
const MAGENTA := Color("ec4899")      # magenta (accent)
const AMBER := Color("f59e0b")        # warm accent
const GREEN := Color("22c55e")        # positive / unlocked
const TEXT := Color("eef0ff")         # near-white
const MUTED := Color("8b8fb0")        # muted label

# --- type sizes (portrait 1080-wide design res) ---------------------------
const SIZE_TITLE := 54
const SIZE_HEADING := 36
const SIZE_BODY := 28
const SIZE_LABEL := 24
const SIZE_SMALL := 20

# A glass-like rounded panel stylebox tinted toward `accent`.
static func panel_style(accent: Color = VIOLET, radius: int = 22, margin: int = 24) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL
	sb.border_color = Color(accent.r, accent.g, accent.b, 0.45)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	return sb

# A filled/outlined button stylebox in `accent`. `filled` toggles a stronger fill.
static func button_style(accent: Color = VIOLET, filled: bool = false, radius: int = 18) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(accent.r, accent.g, accent.b, 0.30 if filled else 0.16)
	sb.border_color = accent
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(14)
	return sb

# A small pill stylebox (balance pills, badges).
static func pill_style(accent: Color = VIOLET) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(accent.r, accent.g, accent.b, 0.18)
	sb.border_color = Color(accent.r, accent.g, accent.b, 0.7)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(999)
	sb.content_margin_left = 20
	sb.content_margin_right = 20
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	return sb

# Convenience: a styled Label.
static func make_label(text: String, size: int = SIZE_BODY, color: Color = TEXT,
		align: int = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

# Convenience: a styled Button in `accent`.
static func make_button(text: String, accent: Color = VIOLET, filled: bool = false) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", SIZE_BODY)
	b.add_theme_color_override("font_color", TEXT if filled else accent)
	var sb := button_style(accent, filled)
	b.add_theme_stylebox_override("normal", sb)
	var hover := button_style(accent, true)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	var disabled := button_style(MUTED, false)
	disabled.bg_color = Color(MUTED.r, MUTED.g, MUTED.b, 0.08)
	b.add_theme_stylebox_override("disabled", disabled)
	return b
