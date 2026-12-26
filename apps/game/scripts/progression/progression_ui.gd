# ProgressionUi — shared presentational helpers for the Phase-5 progression
# surfaces (SPEC §2A/§3/§9): the XP bar, the rank badge + tier colours, star
# rows, stat cells and small panels, all built on the brand `SmTheme` so the
# progression / achievements / challenges screens and the results reward overlay
# read as one system.
#
# This is PURELY presentational — it renders the SERVER-authoritative values a
# screen hands it and computes nothing about progression itself (no XP/rank/star
# logic lives here; that is the contract-mirrored ProgressionDTO, server-owned —
# SPEC §9/§16). Keeping the widgetry here keeps every progression screen DRY and
# keeps a single place for the rank palette.
class_name ProgressionUi
extends RefCounted

# Rank-tier accent palette (SPEC §9 ladder, lowest → highest). A cool→warm sweep
# that reads as "climbing": rookie muted, legend gold. Keyed by the DTO rank id.
const RANK_COLORS := {
	ProgressionDTO.RANK_ROOKIE: Color("8b8fb0"),      # muted slate
	ProgressionDTO.RANK_PULSE: Color("06b6d4"),       # cyan
	ProgressionDTO.RANK_RHYTHM: Color("22c55e"),      # green
	ProgressionDTO.RANK_TEMPO: Color("7c3aed"),       # violet
	ProgressionDTO.RANK_RESONANCE: Color("6366f1"),   # indigo
	ProgressionDTO.RANK_HARMONIC: Color("ec4899"),    # magenta
	ProgressionDTO.RANK_VIRTUOSO: Color("f59e0b"),    # amber
	ProgressionDTO.RANK_LEGEND: Color("fde047"),      # gold
}

const STAR_FILLED := "★"
const STAR_EMPTY := "☆"

# Accent colour for a rank id (falls back to the primary violet for an unknown).
static func rank_color(rank: String) -> Color:
	return RANK_COLORS.get(rank, SmTheme.VIOLET)

# A full-rect deep-midnight background (SPEC §3). mouse_filter IGNORE so it never
# eats input meant for the controls above it.
static func scrim(alpha: float = 1.0) -> ColorRect:
	var bg := ColorRect.new()
	bg.color = Color(SmTheme.BG.r, SmTheme.BG.g, SmTheme.BG.b, alpha)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return bg

# A glass-like rounded panel (SmTheme), tinted toward `accent`.
static func panel(accent: Color = SmTheme.VIOLET, radius: int = 22, margin: int = 24) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", SmTheme.panel_style(accent, radius, margin))
	return pc

# The page title eyebrow + heading (SPEC §3 bold type).
static func header(title: String, eyebrow: String = "") -> VBoxContainer:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	if eyebrow != "":
		col.add_child(SmTheme.make_label(eyebrow.to_upper(), SmTheme.SIZE_LABEL, SmTheme.CYAN))
	col.add_child(SmTheme.make_label(title, SmTheme.SIZE_TITLE, SmTheme.TEXT))
	return col

# The rank badge pill: the tier name in its accent colour. `size` scales the
# font for the progression header vs. a results reward moment.
static func rank_badge(rank: String, size: int = SmTheme.SIZE_HEADING) -> PanelContainer:
	var accent := rank_color(rank)
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", SmTheme.pill_style(accent))
	var l := SmTheme.make_label(rank.capitalize(), size, accent, HORIZONTAL_ALIGNMENT_CENTER)
	pc.add_child(l)
	return pc

# An XP progress bar styled in `accent`. `into`/`span` are the SERVER values
# (xp into this level / xp this level spans); span <= 0 means max level (full).
static func xp_bar(into: int, span: int, accent: Color = SmTheme.VIOLET) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 22)
	bar.min_value = 0
	if span <= 0:
		bar.max_value = 1
		bar.value = 1
	else:
		bar.max_value = span
		bar.value = clampi(into, 0, span)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(accent.r, accent.g, accent.b, 0.12)
	bg.set_corner_radius_all(11)
	var fg := StyleBoxFlat.new()
	fg.bg_color = accent
	fg.set_corner_radius_all(11)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fg)
	return bar

# A star row (SPEC §9 stars): `filled` filled stars of `total`, amber on muted.
static func stars_row(filled: int, total: int = ProgressionDTO.MAX_STARS_PER_CHART,
		size: int = SmTheme.SIZE_BODY) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	var f := clampi(filled, 0, total)
	for i in range(total):
		var on := i < f
		row.add_child(SmTheme.make_label(
			STAR_FILLED if on else STAR_EMPTY,
			size, SmTheme.AMBER if on else SmTheme.MUTED))
	return row

# A caption/value stat cell (centre aligned).
static func stat(caption: String, value: String, color: Color = SmTheme.TEXT) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.add_child(SmTheme.make_label(value, SmTheme.SIZE_HEADING, color, HORIZONTAL_ALIGNMENT_CENTER))
	v.add_child(SmTheme.make_label(caption.to_upper(), SmTheme.SIZE_SMALL, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	return v

# A small coloured chip/badge (category tag, "NEW", etc.).
static func chip(text: String, accent: Color = SmTheme.VIOLET) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", SmTheme.pill_style(accent))
	pc.add_child(SmTheme.make_label(text, SmTheme.SIZE_SMALL, accent, HORIZONTAL_ALIGNMENT_CENTER))
	return pc

# A thin determinate progress bar for an achievement / challenge (0..target).
static func mini_bar(progress: int, target: int, accent: Color = SmTheme.CYAN) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 12)
	bar.min_value = 0
	bar.max_value = maxi(1, target)
	bar.value = clampi(progress, 0, maxi(1, target))
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(accent.r, accent.g, accent.b, 0.12)
	bg.set_corner_radius_all(6)
	var fg := StyleBoxFlat.new()
	fg.bg_color = accent
	fg.set_corner_radius_all(6)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fg)
	return bar

# A back button that returns to DISCOVER (the progression surfaces hang off the
# discover hub). Kept here so all three screens use one styling + nav target.
static func back_button(label: String = "Back") -> Button:
	return SmTheme.make_button(label, SmTheme.MUTED, false)

# Human label for an achievement category (SPEC §9).
static func category_label(category: String) -> String:
	match category:
		"milestone": return "Milestone"
		"skill": return "Skill"
		"discovery": return "Discovery"
		"progression": return "Progression"
		"artist": return "Artist"
		_: return category.capitalize()

# Accent for an achievement category (keeps the grid visually grouped).
static func category_color(category: String) -> Color:
	match category:
		"milestone": return SmTheme.CYAN
		"skill": return SmTheme.MAGENTA
		"discovery": return SmTheme.GREEN
		"progression": return SmTheme.VIOLET
		"artist": return SmTheme.AMBER
		_: return SmTheme.MUTED
