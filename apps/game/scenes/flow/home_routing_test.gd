# The World Board (State.WORLD_BOARD) is the home / central hub: launch goes
# straight to it, and the other home surfaces are reachable one tap off the board.
# These lock in the routing so the game never regresses to the bare
# difficulty-picker home. The legacy tour board (State.TOUR) stays reachable as a
# secondary "Tour" surface and keeps its own nav wiring.
extends TestBase

const SplashScript := preload("res://scenes/flow/splash.gd")
const WorldBoardScript := preload("res://scenes/board/world_board.gd")
const TourBoardScript := preload("res://scripts/tour/tour_board.gd")

func after_each() -> void:
	GameFlow.state = GameFlow.State.BOOT
	GameFlow.pending_leaderboard_scope = "global"

func test_splash_launches_into_the_world_board() -> void:
	var s = SplashScript.new()
	s._advance()
	assert_eq(GameFlow.state, GameFlow.State.WORLD_BOARD, "splash enters the World Board, not song select")
	s.free()

func test_world_board_nav_reaches_library() -> void:
	var b = WorldBoardScript.new()   # NOT in tree → no _ready/network
	b._go(GameFlow.State.SONG_SELECT)
	assert_eq(GameFlow.state, GameFlow.State.SONG_SELECT, "Library reachable from the World Board")
	b.free()

func test_world_board_nav_rankings_primes_scope() -> void:
	var b = WorldBoardScript.new()
	b._go(GameFlow.State.LEADERBOARD)
	assert_eq(GameFlow.state, GameFlow.State.LEADERBOARD, "Rankings reachable from the World Board")
	assert_eq(GameFlow.pending_leaderboard_scope, "global", "board primes the global board scope")
	b.free()

func test_world_board_nav_reaches_settings_and_tour() -> void:
	var b = WorldBoardScript.new()
	b._go(GameFlow.State.SETTINGS)
	assert_eq(GameFlow.state, GameFlow.State.SETTINGS, "Settings reachable from the World Board")
	b._go(GameFlow.State.TOUR)
	assert_eq(GameFlow.state, GameFlow.State.TOUR, "legacy Tour reachable from the World Board")
	b.free()

func test_legacy_tour_board_nav_still_works() -> void:
	var b = TourBoardScript.new()
	b._go(GameFlow.State.SONG_SELECT)
	assert_eq(GameFlow.state, GameFlow.State.SONG_SELECT, "legacy tour board nav preserved")
	b.free()
