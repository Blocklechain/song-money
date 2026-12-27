# The World Board (State.TOUR) is the home / central hub: launch goes straight to
# it, and the other home surfaces are reachable one tap off the board. These lock
# in the routing so the game never regresses to the bare difficulty-picker home.
extends TestBase

const SplashScript := preload("res://scenes/flow/splash.gd")
const TourBoardScript := preload("res://scripts/tour/tour_board.gd")

func after_each() -> void:
	GameFlow.state = GameFlow.State.BOOT
	GameFlow.pending_leaderboard_scope = "global"

func test_splash_launches_into_the_world_board() -> void:
	var s = SplashScript.new()
	s._advance()
	assert_eq(GameFlow.state, GameFlow.State.TOUR, "splash enters the World Board, not song select")
	s.free()

func test_board_nav_reaches_quick_play_library() -> void:
	var b = TourBoardScript.new()   # NOT in tree → no _ready/network
	b._go(GameFlow.State.SONG_SELECT)
	assert_eq(GameFlow.state, GameFlow.State.SONG_SELECT, "Library reachable from the board")
	b.free()

func test_board_nav_rankings_primes_scope() -> void:
	var b = TourBoardScript.new()
	b._go(GameFlow.State.LEADERBOARD)
	assert_eq(GameFlow.state, GameFlow.State.LEADERBOARD, "Rankings reachable from the board")
	assert_eq(GameFlow.pending_leaderboard_scope, "global", "board primes the global board scope")
	b.free()

func test_board_nav_reaches_settings_and_progression() -> void:
	var b = TourBoardScript.new()
	b._go(GameFlow.State.SETTINGS)
	assert_eq(GameFlow.state, GameFlow.State.SETTINGS, "Settings reachable from the board")
	b._go(GameFlow.State.PROGRESSION)
	assert_eq(GameFlow.state, GameFlow.State.PROGRESSION, "Progression reachable from the board")
	b.free()
