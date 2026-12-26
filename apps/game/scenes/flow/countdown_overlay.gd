# CountdownOverlay — the pre-roll count-in display (SPEC §4 "countdown").
#
# Listens to GameFlow's count-in and shows 3 → 2 → 1 → GO, then hides itself once
# playback begins. It only mirrors GameFlow's `countdown_tick`/`play_state_changed`
# signals — it does no timing of its own (the count-in clock lives in GameFlow,
# and the authoritative music clock lives in Conductor; SPEC §5).
extends Control

@onready var _label: Label = $Count

func _ready() -> void:
	visible = GameFlow.play_state == GameFlow.PlayState.COUNTDOWN
	GameFlow.countdown_tick.connect(_on_countdown_tick)
	GameFlow.play_state_changed.connect(_on_play_state_changed)

func _on_countdown_tick(count: int) -> void:
	_label.text = "GO" if count <= 0 else str(count)

func _on_play_state_changed(_from: int, to_state: int) -> void:
	visible = to_state == GameFlow.PlayState.COUNTDOWN
