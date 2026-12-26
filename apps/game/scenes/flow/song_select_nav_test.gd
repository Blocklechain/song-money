# The front screen must surface the World Tour (and song browser) — not only the
# quick-play difficulty picker. Verifies the nav handoff sets the right state.
extends TestBase

const SongSelectScript := preload("res://scenes/flow/song_select.gd")

func after_each() -> void:
	GameFlow.state = GameFlow.State.BOOT

func test_go_routes_to_world_tour() -> void:
	var s = SongSelectScript.new()
	s.go(GameFlow.State.TOUR)
	assert_eq(GameFlow.state, GameFlow.State.TOUR, "World Tour reachable from the front screen")
	s.free()

func test_choose_still_launches_quick_play() -> void:
	var s = SongSelectScript.new()
	s.choose(Difficulty.MEDIUM)
	assert_eq(GameFlow.state, GameFlow.State.PLAYING, "quick play still works")
	assert_eq(GameFlow.pending_difficulty, Difficulty.MEDIUM)
	s.free()
