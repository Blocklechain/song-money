# SettingsHub — a small self-contained menu that opens the two Phase-5 settings
# screens (SPEC §7). Palette-accessibility slice.
#
# It is self-contained so it works whether or not a GameFlow SETTINGS state has
# been wired yet (that nav wiring is cross-cutting — it lives in the lead-owned
# game_flow.gd / project.godot, see scripts/settings/README.md). The hub instances
# a sub-screen as a child overlay and connects to its `closed` signal to return;
# the sub-screens also run standalone (their Back falls through to GameFlow when
# no `closed` listener is attached).
extends Control

const PALETTE_PICKER := preload("res://scenes/settings/palette_picker.tscn")
const ACCESSIBILITY := preload("res://scenes/settings/accessibility_settings.tscn")
# Account & Privacy (SPEC §14, §15; Apple Guideline 5.1.1(v) — in-app account
# deletion must be reachable). The screen is self-contained + emits `closed`, so
# it opens as a hub sub-screen exactly like the two above.
const ACCOUNT_SETTINGS := preload("res://scenes/settings/account_settings.tscn")
# Calibration (SPEC §5) — audio-latency + visual-offset tuning. Opens as a hub
# sub-screen exactly like the others (it emits `closed`).
const CALIBRATION := preload("res://scenes/calibration/calibration.tscn")

var _menu: Control = null
var _active_child: Control = null

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_menu()

func _build_menu() -> void:
	# Premium animated environment — never a plain near-black fill.
	add_child(SmBackground.make())

	_menu = VBoxContainer.new()
	_menu.set_anchors_preset(Control.PRESET_CENTER)
	_menu.add_theme_constant_override("separation", 24)
	add_child(_menu)

	_menu.add_child(SmTheme.make_label("Settings", SmTheme.SIZE_TITLE, SmTheme.VIOLET, HORIZONTAL_ALIGNMENT_CENTER))

	var palette_btn := SmTheme.make_button("Visualizer Palette", SmTheme.VIOLET, true)
	palette_btn.pressed.connect(_open.bind(PALETTE_PICKER))
	_menu.add_child(palette_btn)

	var access_btn := SmTheme.make_button("Accessibility & Performance", SmTheme.CYAN, true)
	access_btn.pressed.connect(_open.bind(ACCESSIBILITY))
	_menu.add_child(access_btn)

	var calibration_btn := SmTheme.make_button("Calibration", SmTheme.CYAN, true)
	calibration_btn.pressed.connect(_open.bind(CALIBRATION))
	_menu.add_child(calibration_btn)

	var account_btn := SmTheme.make_button("Account & Privacy", SmTheme.MAGENTA, true)
	account_btn.pressed.connect(_open.bind(ACCOUNT_SETTINGS))
	_menu.add_child(account_btn)

	var back_btn := SmTheme.make_button("Back", SmTheme.MUTED)
	back_btn.pressed.connect(_on_back)
	_menu.add_child(back_btn)

func _open(scene: PackedScene) -> void:
	if _active_child != null:
		return
	var child := scene.instantiate()
	_active_child = child
	if child.has_signal("closed"):
		child.closed.connect(_close_active)
	_menu.visible = false
	add_child(child)

func _close_active() -> void:
	if _active_child != null:
		_active_child.queue_free()
		_active_child = null
	if _menu != null:
		_menu.visible = true

func _on_back() -> void:
	GameFlow.to_state(GameFlow.State.WORLD_BOARD)
