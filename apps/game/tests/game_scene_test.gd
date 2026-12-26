# game_scene_test.gd — headless composition check for the assembled Phase-2
# scene (scenes/game/game.tscn). Verifies the integrator instantiates and wires
# its parts without a renderer, and that difficulty selection loads a fixture and
# enters the gameplay loop. The full timed playthrough is the separate acceptance
# test (acceptance_playthrough_test.gd); this only proves the scene composes.
extends TestBase

func test_game_scene_composes_and_selects_difficulty() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	assert_not_null(tree, "main loop is SceneTree")
	if tree == null:
		return

	var packed := load("res://scenes/game/game.tscn") as PackedScene
	assert_not_null(packed, "game.tscn loads")
	if packed == null:
		return

	var scene := packed.instantiate() as Control
	assert_not_null(scene, "game.tscn instantiates")
	# Build directly: nodes added during a SceneTree-script's _initialize do not
	# enter the tree synchronously, so we drive composition via the idempotent
	# build() seam instead of waiting for _ready (SPEC §23 headless testability).
	scene.build()

	# Composed parts. The visualizer is the shared VisualizerHost (SPEC §7), NOT a
	# single hard-wired bars mode — so a song's artist-selected mode/palette can
	# drive gameplay. It sits behind the lanes and ignores input.
	var host := scene.get_node_or_null("VisualizerHost") as VisualizerHost
	assert_not_null(host, "VisualizerHost composed behind gameplay (SPEC §7)")
	if host != null:
		assert_true(host.z_index < 0, "visualizer host sits behind gameplay")
		assert_eq(host.mouse_filter, Control.MOUSE_FILTER_IGNORE, "host never intercepts taps")
	assert_not_null(scene.get_node_or_null("Playfield"), "playfield composed (SPEC §4)")
	assert_not_null(scene.get_node_or_null("LaneInput"), "lane input composed (SPEC §4/§5)")
	assert_not_null(scene.get_node_or_null("DifficultySelect"), "difficulty select composed")

	# A song's artist-selected VisualizerConfig (handed through GameFlow) reaches
	# real gameplay: play() must mount that mode + palette on the host (SPEC §7).
	GameFlow.pending_visualizer = {
		"mode": "radial",
		"intensity": "subtle",
		"palette": {"primary": "#00ff00"},
	}

	# Selecting a difficulty loads the fixture + enters the gameplay loop.
	var started: bool = scene.play(Difficulty.MEDIUM)
	assert_true(started, "play(medium) loaded the fixture + started the loop")
	assert_eq(GameFlow.state, GameFlow.State.PLAYING, "screen state → PLAYING")
	assert_eq(GameFlow.play_state, GameFlow.PlayState.COUNTDOWN, "gameplay loop → COUNTDOWN (pre-roll)")
	if host != null:
		assert_eq(host.active_mode(), "radial", "artist-selected mode drives gameplay (not a hard bars mount)")
		assert_eq(host.active_visualizer().palette().primary, Color("00ff00"), "artist palette applied")
		assert_eq(host.active_visualizer().effective_intensity(), "subtle", "artist intensity (player-clamped) applied")

	# Reset the shared autoload + tear the scene down so later suites start clean
	# (freeing the node drops its SignalBus connections).
	GameFlow.pending_visualizer = {}
	GameFlow.quit_to_menu()
	scene.free()
	assert_eq(GameFlow.play_state, GameFlow.PlayState.IDLE, "GameFlow reset to IDLE")

# A song with NO stored VisualizerConfig falls back to the brand default (bars +
# brand palette) — no regression from the old hard bars mount (SPEC §7).
func test_game_scene_defaults_to_bars_when_song_has_no_config() -> void:
	var packed := load("res://scenes/game/game.tscn") as PackedScene
	assert_not_null(packed, "game.tscn loads")
	if packed == null:
		return
	var scene := packed.instantiate() as Control
	scene.build()
	GameFlow.pending_visualizer = {}
	var started: bool = scene.play(Difficulty.EASY)
	assert_true(started, "play(easy) started")
	var host := scene.get_node_or_null("VisualizerHost") as VisualizerHost
	assert_not_null(host, "VisualizerHost present")
	if host != null:
		assert_eq(host.active_mode(), "bars", "no song config → brand default bars")
		assert_eq(host.active_visualizer().palette().primary, Color("7c3aed"), "brand violet primary")
	GameFlow.quit_to_menu()
	scene.free()
