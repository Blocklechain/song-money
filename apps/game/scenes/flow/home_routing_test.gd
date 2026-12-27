# The World Board (State.WORLD_BOARD) is the home / central hub: launch goes
# straight to it, and Settings is reachable from the board. These lock in the
# routing so the game never regresses to the bare difficulty-picker home. The
# Discover (catalog) and legacy Tour screens were removed — the board is the hub.
extends TestBase

const SplashScript := preload("res://scenes/flow/splash.gd")
const WorldBoardScript := preload("res://scenes/board/world_board.gd")

func after_each() -> void:
	GameFlow.state = GameFlow.State.BOOT
	GameFlow.pending_leaderboard_scope = "global"

func test_splash_launches_into_the_world_board() -> void:
	var s = SplashScript.new()
	s._advance()
	assert_eq(GameFlow.state, GameFlow.State.WORLD_BOARD, "splash enters the World Board, not song select")
	s.free()

func test_world_board_nav_reaches_settings() -> void:
	var b = WorldBoardScript.new()   # NOT in tree → no _ready/network
	b._go(GameFlow.State.SETTINGS)
	assert_eq(GameFlow.state, GameFlow.State.SETTINGS, "Settings reachable from the World Board")
	b.free()

func test_settings_back_returns_to_the_board() -> void:
	# Settings' Back routes home to the World Board (not the removed Discover).
	var hub = load("res://scenes/settings/settings_hub.gd").new()
	hub._on_back()
	assert_eq(GameFlow.state, GameFlow.State.WORLD_BOARD, "Settings Back returns to the board")
	hub.free()
