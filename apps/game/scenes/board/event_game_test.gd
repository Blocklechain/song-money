# The event mini-game scene composes for each kind, and the GameFlow handoff
# carries the reward back to the board.
extends TestBase

const EventGameScript := preload("res://scenes/board/event_game.gd")

func after_each() -> void:
	GameFlow.clear_board_event()

func test_builds_for_each_kind() -> void:
	for k in [EventMiniGame.KIND_ECHO, EventMiniGame.KIND_BEAT, EventMiniGame.KIND_PITCH]:
		var g = EventGameScript.new()
		g._kind = k
		g.build()               # compose only (no timers/tones)
		assert_true(g.get_child_count() > 0, "event game kind %d composes a UI" % k)
		g.free()

func test_board_event_handoff_round_trip() -> void:
	GameFlow.start_board_event(EventMiniGame.KIND_BEAT, GameFlow.State.WORLD_BOARD)
	assert_eq(int(GameFlow.pending_event["kind"]), EventMiniGame.KIND_BEAT)
	assert_eq(int(GameFlow.pending_event["return_to"]), GameFlow.State.WORLD_BOARD)
	GameFlow.finish_board_event({"coins": 50, "dice": 1, "score": 0.7})
	assert_eq(int(GameFlow.pending_event["result"]["coins"]), 50)
	GameFlow.clear_board_event()
	assert_true(GameFlow.pending_event.is_empty(), "cleared after resolve")
