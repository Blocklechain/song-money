# SongSelectScreen — the minimal song + difficulty select (SPEC §2A select,
# §4 difficulty select, §3 brand).
#
# Phase 2 ships one bundled fixture song, so this lists that single song as a
# card and offers the three difficulties. Choosing one hands the difficulty to
# GameFlow (pending_difficulty) and transitions the screen to PLAYING, which
# GameFlow swaps to the assembled gameplay scene (scenes/game/game.tscn); that
# scene reads pending_difficulty in its _ready and autostarts the chart.
#
# It owns no gameplay or timing logic — purely front-of-house navigation UI.
extends Control

# The one bundled song (assets/fixtures). Title/artist match the metadata the
# gameplay scene stamps onto the results screen.
const SONG_TITLE := "Fixture Track"
const SONG_ARTIST := "song.money"

# Brand palette (SPEC §3).
const C_BG := Color("05060f")
const C_PANEL := Color(0.08, 0.09, 0.16, 0.85)
const C_VIOLET := Color("7c3aed")
const C_CYAN := Color("06b6d4")
const C_MAGENTA := Color("ec4899")
const C_TEXT := Color("eef0ff")
const C_MUTED := Color("8b8fb0")

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_ui()

# The difficulty-choice handoff: arm GameFlow with the pick, then advance the
# screen to PLAYING (GameFlow swaps in the gameplay scene). Public so a headless
# smoke test can exercise the handoff without a rendered button.
func choose(difficulty: String) -> void:
	if not Difficulty.is_valid(difficulty):
		push_warning("SongSelect.choose: invalid difficulty '%s'" % difficulty)
		return
	GameFlow.pending_difficulty = difficulty
	GameFlow.to_state(GameFlow.State.PLAYING)

# Navigate to a top-level destination (World Tour, song browser…). Public so a
# headless smoke test can exercise it without a rendered button.
func go(state: int) -> void:
	GameFlow.to_state(state)

func _nav_button(text: String, color: Color, state: int) -> Button:
	var b := _difficulty_button(text, Difficulty.EASY, color)
	# Rewire: the shared button builder connects to choose(); replace it with a
	# navigation handler to the given destination state.
	for conn in b.pressed.get_connections():
		b.pressed.disconnect(conn["callable"])
	b.pressed.connect(func(): go(state))
	return b

# ---------------------------------------------------------------------------
func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = C_BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 72)
	margin.add_theme_constant_override("margin_right", 72)
	margin.add_theme_constant_override("margin_top", 120)
	margin.add_theme_constant_override("margin_bottom", 120)
	add_child(margin)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 40)
	margin.add_child(col)

	# Brand + the headline entry point: the World Tour board meta. The quick-play
	# song/difficulty picker lives below it.
	col.add_child(_label("song.money", 60, C_MAGENTA, true))
	col.add_child(_nav_button("▶  WORLD TOUR", C_MAGENTA, GameFlow.State.TOUR))
	col.add_child(_nav_button("Browse Songs", C_CYAN, GameFlow.State.DISCOVER))

	col.add_child(_label("— or quick play —", 26, C_MUTED, true))
	col.add_child(_label("SELECT SONG", 36, C_CYAN, true))
	col.add_child(_song_card())
	col.add_child(_label("CHOOSE DIFFICULTY", 30, C_MUTED, true))

	var buttons := VBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 24)
	col.add_child(buttons)
	buttons.add_child(_difficulty_button("Easy", Difficulty.EASY, C_CYAN))
	buttons.add_child(_difficulty_button("Medium", Difficulty.MEDIUM, C_VIOLET))
	buttons.add_child(_difficulty_button("Hard", Difficulty.HARD, C_MAGENTA))

func _song_card() -> PanelContainer:
	var pc := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = C_PANEL
	sb.border_color = Color(C_VIOLET.r, C_VIOLET.g, C_VIOLET.b, 0.4)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(24)
	sb.set_content_margin_all(28)
	pc.add_theme_stylebox_override("panel", sb)

	var inner := VBoxContainer.new()
	inner.alignment = BoxContainer.ALIGNMENT_CENTER
	inner.add_theme_constant_override("separation", 6)
	pc.add_child(inner)
	inner.add_child(_label(SONG_TITLE, 54, C_TEXT, true))
	inner.add_child(_label(SONG_ARTIST, 30, C_MUTED))
	return pc

func _difficulty_button(text: String, difficulty: String, color: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(440, 108)
	b.add_theme_font_size_override("font_size", 40)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color.r, color.g, color.b, 0.16)
	sb.border_color = color
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(22)
	sb.set_content_margin_all(16)
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate() as StyleBoxFlat
	hover.bg_color = Color(color.r, color.g, color.b, 0.3)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.add_theme_color_override("font_color", color)
	b.pressed.connect(func(): choose(difficulty))
	return b

func _label(text: String, size: int, color: Color, bold := false) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if bold:
		l.add_theme_constant_override("outline_size", 0)
	return l
