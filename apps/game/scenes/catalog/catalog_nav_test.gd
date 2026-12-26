# catalog_nav_test.gd — the Phase-3 GameFlow nav EXTENSION (SPEC §23). Confirms
# the new screen states + view slots are registered, the additive register_view()
# path works, the four Phase-3 scenes parse + attach their scripts, and the
# catalog→detail handoff (pending_song_id) mirrors the Phase-2 pattern. Navigation
# is opt-in (only boot.gd arms it), so this asserts state/handoff, not a real swap.
extends TestBase

func test_new_states_registered() -> void:
	# The appended states exist (and keep distinct values).
	assert_true(GameFlow.State.SONG_DETAIL != GameFlow.State.PLAYING)
	assert_true(GameFlow.State.WALLET != GameFlow.State.STORE)
	# Original values are preserved (DISCOVER was reserved at index 3 in Phase 2).
	assert_eq(GameFlow.State.BOOT, 0, "BOOT value unchanged")
	assert_eq(GameFlow.State.RESULTS, 8, "RESULTS value unchanged (new states appended after it)")

func test_view_slots_registered() -> void:
	assert_eq(GameFlow._view_for(GameFlow.State.DISCOVER), "res://scenes/catalog/catalog.tscn")
	assert_eq(GameFlow._view_for(GameFlow.State.SONG_DETAIL), "res://scenes/catalog/song_detail.tscn")
	assert_eq(GameFlow._view_for(GameFlow.State.WALLET), "res://scenes/economy/wallet.tscn")
	assert_eq(GameFlow._view_for(GameFlow.State.STORE), "res://scenes/economy/store.tscn")
	# RESULTS still has no view (the gameplay scene presents it internally).
	assert_eq(GameFlow._view_for(GameFlow.State.RESULTS), "", "RESULTS has no view (unchanged)")

func test_register_view_is_additive_and_overrides() -> void:
	# Register a brand-new slot (MENU had none) and override an existing one.
	GameFlow.register_view(GameFlow.State.MENU, "res://scenes/flow/splash.tscn")
	assert_eq(GameFlow._view_for(GameFlow.State.MENU), "res://scenes/flow/splash.tscn")
	GameFlow.register_view(GameFlow.State.WALLET, "res://scenes/flow/splash.tscn")
	assert_eq(GameFlow._view_for(GameFlow.State.WALLET), "res://scenes/flow/splash.tscn", "runtime registration wins")
	# Clean up so other suites see the original const mapping.
	GameFlow._extra_views.erase(GameFlow.State.MENU)
	GameFlow._extra_views.erase(GameFlow.State.WALLET)
	assert_eq(GameFlow._view_for(GameFlow.State.WALLET), "res://scenes/economy/wallet.tscn", "restored")

func test_phase3_scenes_bind() -> void:
	for path in ["res://scenes/catalog/catalog.tscn", "res://scenes/catalog/song_detail.tscn",
			"res://scenes/economy/wallet.tscn", "res://scenes/economy/store.tscn"]:
		var scene := load(path)
		assert_not_null(scene, "%s loads" % path)
		var inst = scene.instantiate()
		assert_true(inst.get_script() != null, "%s script attached" % path)
		inst.free()

func test_scene_public_methods_present() -> void:
	var catalog = load("res://scenes/catalog/catalog.tscn").instantiate()
	assert_true(catalog.has_method("open_song"), "catalog exposes open_song")
	catalog.free()
	var detail = load("res://scenes/catalog/song_detail.tscn").instantiate()
	assert_true(detail.has_method("load_song"), "detail exposes load_song")
	assert_true(detail.has_method("play"), "detail exposes play")
	detail.free()
	var wallet = load("res://scenes/economy/wallet.tscn").instantiate()
	assert_true(wallet.has_method("refresh"), "wallet exposes refresh")
	wallet.free()
	var store = load("res://scenes/economy/store.tscn").instantiate()
	assert_true(store.has_method("load_products"), "store exposes load_products")
	store.free()

func test_open_song_handoff() -> void:
	var catalog = load("res://scenes/catalog/catalog.tscn").instantiate()
	var prior_state: int = GameFlow.state
	GameFlow.pending_song_id = ""
	catalog.open_song("11111111-1111-4111-8111-111111111111")
	assert_eq(GameFlow.pending_song_id, "11111111-1111-4111-8111-111111111111", "song id handed to GameFlow")
	assert_eq(GameFlow.state, GameFlow.State.SONG_DETAIL, "screen advanced to SONG_DETAIL")
	# Restore live GameFlow for the rest of the run.
	GameFlow.pending_song_id = ""
	GameFlow.to_state(prior_state)
	catalog.free()
