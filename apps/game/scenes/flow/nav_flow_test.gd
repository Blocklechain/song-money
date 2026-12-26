# nav_flow_test.gd — headless smoke test for the launch navigation path
# (boot → splash → song select → gameplay). It confirms the two new front-of-
# house view scenes parse + attach their scripts, and that choosing a difficulty
# on the song-select screen hands GameFlow the pick and advances the screen state
# to PLAYING (the cue GameFlow uses to swap in the gameplay scene, which reads
# pending_difficulty on _ready). The actual scene SWAP is a running-game behaviour
# (navigation is opt-in via GameFlow.enable_navigation, which only boot.gd calls),
# so this asserts the state/handoff, not a rendered swap.
extends TestBase

func test_splash_scene_loads_and_binds() -> void:
	var scene := load("res://scenes/flow/splash.tscn")
	assert_not_null(scene, "splash.tscn loads")
	var inst = scene.instantiate()
	assert_true(inst.get_script() != null, "splash script attached")
	inst.free()

func test_song_select_scene_loads_and_binds() -> void:
	var scene := load("res://scenes/flow/song_select.tscn")
	assert_not_null(scene, "song_select.tscn loads")
	var inst = scene.instantiate()
	assert_true(inst.get_script() != null, "song_select script attached")
	assert_true(inst.has_method("choose"), "song_select exposes choose()")
	inst.free()

func test_choice_arms_gameflow_for_gameplay() -> void:
	# Choosing a difficulty must hand GameFlow the pick and move the screen to
	# PLAYING. (Not added to the tree: _ready — which would build UI / start the
	# splash timer — does not run, so we exercise the pure handoff.)
	var scene := load("res://scenes/flow/song_select.tscn")
	var inst = scene.instantiate()
	# Record the prior live-autoload state so we leave it clean for other suites.
	var prior_state: int = GameFlow.state
	GameFlow.pending_difficulty = ""

	inst.choose(Difficulty.MEDIUM)
	assert_eq(GameFlow.pending_difficulty, Difficulty.MEDIUM, "chosen difficulty handed to GameFlow")
	assert_eq(GameFlow.state, GameFlow.State.PLAYING, "screen state advanced to PLAYING (gameplay cue)")

	# Restore live GameFlow for the rest of the run.
	GameFlow.pending_difficulty = ""
	GameFlow.to_state(prior_state)
	inst.free()
