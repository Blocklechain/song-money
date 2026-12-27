# SplashScreen — the cinematic entry screen (SPEC §2A splash, §3 brand).
#
# Minimal but real: a deep-black screen with the bold song.money wordmark in the
# electric cyan/violet accent, shown briefly, then it hands off to song select
# via GameFlow. A tap / confirm skips the wait. It owns no game state and no
# timing logic — purely a front-of-house transition.
extends Control

# How long the wordmark holds before auto-advancing (SPEC §3: smooth, not slow).
const SPLASH_SECONDS := 1.4

# Brand palette (SPEC §3).
const C_BG := Color("05060f")
const C_VIOLET := Color("7c3aed")
const C_CYAN := Color("06b6d4")
const C_MUTED := Color("8b8fb0")

var _advanced := false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	get_tree().create_timer(SPLASH_SECONDS).timeout.connect(_advance)

func _unhandled_input(event: InputEvent) -> void:
	var tapped := event.is_action_pressed("confirm") or event.is_action_pressed("touch")
	if not tapped and event is InputEventScreenTouch and event.pressed:
		tapped = true
	if not tapped and event is InputEventMouseButton and event.pressed:
		tapped = true
	if tapped:
		_advance()

func _advance() -> void:
	if _advanced:
		return
	_advanced = true
	# The World Board is the home / central hub of the game: launch straight into
	# the player's living world, not a difficulty picker.
	GameFlow.to_state(GameFlow.State.WORLD_BOARD)

func _build_ui() -> void:
	# Premium animated environment — never a plain near-black fill.
	add_child(SmBackground.make())

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 10)
	center.add_child(col)

	col.add_child(_label("song.money", 92, C_CYAN))
	col.add_child(_label("RHYTHM", 44, C_VIOLET))
	col.add_child(_label("tap to begin", 26, C_MUTED))

func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l
