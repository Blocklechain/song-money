# PauseMenu — the in-gameplay pause overlay (SPEC §4: pause/restart; §3 feel).
#
# A self-contained Control the gameplay scene drops on top of the playfield. It
# shows itself whenever GameFlow enters PlayState.PAUSED and drives the three
# pause actions straight through GameFlow's public API (resume / restart / quit).
# It renders no notes and owns no timing — purely flow UI.
extends Control

@onready var _resume_button: Button = $Panel/Buttons/ResumeButton
@onready var _restart_button: Button = $Panel/Buttons/RestartButton
@onready var _quit_button: Button = $Panel/Buttons/QuitButton

func _ready() -> void:
	# Stay interactive while the music clock is frozen; the menu is not paused.
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = GameFlow.play_state == GameFlow.PlayState.PAUSED
	_resume_button.pressed.connect(_on_resume)
	_restart_button.pressed.connect(_on_restart)
	_quit_button.pressed.connect(_on_quit)
	GameFlow.play_state_changed.connect(_on_play_state_changed)

func _on_play_state_changed(_from: int, to_state: int) -> void:
	visible = to_state == GameFlow.PlayState.PAUSED
	if visible:
		_resume_button.grab_focus()

func _on_resume() -> void:
	GameFlow.resume()

func _on_restart() -> void:
	GameFlow.restart()

func _on_quit() -> void:
	GameFlow.quit_to_menu()
