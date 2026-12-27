# The quick-play screen offers a way back to the World Board (the home/hub) and
# the difficulty picker. Verifies the nav handoff sets the right state.
extends TestBase

const SongSelectScript := preload("res://scenes/flow/song_select.gd")

func after_each() -> void:
	GameFlow.state = GameFlow.State.BOOT

func test_go_routes_back_to_board() -> void:
	var s = SongSelectScript.new()
	s.go(GameFlow.State.WORLD_BOARD)
	assert_eq(GameFlow.state, GameFlow.State.WORLD_BOARD, "World Board reachable from quick play")
	s.free()

func test_choose_still_launches_quick_play() -> void:
	var s = SongSelectScript.new()
	s.choose(Difficulty.MEDIUM)
	assert_eq(GameFlow.state, GameFlow.State.PLAYING, "quick play still works")
	assert_eq(GameFlow.pending_difficulty, Difficulty.MEDIUM)
	s.free()
