# Regression: the gameplay Controls that cover the play field MUST be
# input-transparent (mouse_filter = IGNORE), or touch events are swallowed as GUI
# input and never reach LaneInput._unhandled_input — i.e. tapping silently does
# nothing on device (keyboard still works, since key events ignore mouse_filter).
# This guards the exact bug where Playfield + the GameScene root defaulted to STOP.
extends TestBase

func _root_of(path: String) -> Control:
	var packed: PackedScene = load(path)
	assert_not_null(packed, "scene loads: %s" % path)
	var node = packed.instantiate()   # instantiate() does NOT run _ready (no tree)
	return node as Control

func test_game_scene_root_is_input_transparent() -> void:
	var n := _root_of("res://scenes/game/game.tscn")
	assert_eq(n.mouse_filter, Control.MOUSE_FILTER_IGNORE,
		"GameScene root must not eat play-field taps")
	n.free()

func test_playfield_is_input_transparent() -> void:
	var n := _root_of("res://scenes/gameplay/playfield.tscn")
	assert_eq(n.mouse_filter, Control.MOUSE_FILTER_IGNORE,
		"Playfield must let taps fall through to LaneInput")
	n.free()

func test_countdown_overlay_is_input_transparent() -> void:
	var n := _root_of("res://scenes/flow/countdown_overlay.tscn")
	assert_eq(n.mouse_filter, Control.MOUSE_FILTER_IGNORE,
		"Countdown overlay must let taps through during the count-in")
	n.free()
