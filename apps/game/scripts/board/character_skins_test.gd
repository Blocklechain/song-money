# The unlockable character/skin catalog + its progress-driven unlock rules.
extends TestBase

func _fresh() -> BoardState:
	return BoardState.new_player(BoardModel.melody_meadow())

func test_catalog_and_fallback() -> void:
	assert_true(CharacterSkins.ids().size() >= 3)
	assert_eq(CharacterSkins.by_id("orb").id, "orb")
	assert_eq(CharacterSkins.by_id("does_not_exist").id, "orb", "unknown falls back to orb")

func test_unlock_gating_by_progress() -> void:
	var s := _fresh()
	assert_true(CharacterSkins.is_unlocked("orb", s))
	assert_false(CharacterSkins.is_unlocked("cube", s))
	s.completed_board_ids = [1]
	assert_true(CharacterSkins.is_unlocked("cube", s))
	assert_false(CharacterSkins.is_unlocked("prism", s))
	s.completed_board_ids = [1, 2, 3]
	assert_true(CharacterSkins.is_unlocked("prism", s))

func test_refresh_unlocks_earned_skins() -> void:
	var s := _fresh()
	s.completed_board_ids = [1]
	var gained := CharacterSkins.refresh(s)
	assert_true(gained.has("cube"))
	assert_true(s.is_skin_unlocked("cube"))
	# idempotent — refreshing again gains nothing new
	assert_true(CharacterSkins.refresh(s).is_empty())

func test_new_skins_unlock_thresholds() -> void:
	var s := _fresh()
	for id in ["comet", "crown"]:
		assert_false(CharacterSkins.is_unlocked(id, s), "%s locked at start" % id)
	s.completed_board_ids = [1, 2, 3, 4]
	assert_true(CharacterSkins.is_unlocked("comet", s), "comet after 4 boards")
	assert_false(CharacterSkins.is_unlocked("crown", s), "crown needs 6")
	s.completed_board_ids = [1, 2, 3, 4, 5, 6]
	assert_true(CharacterSkins.is_unlocked("crown", s), "crown after 6")

func test_next_unlocked_cycles() -> void:
	var s := _fresh()
	assert_eq(CharacterSkins.next_unlocked("orb", s), "orb", "only orb unlocked → stays")
	s.unlock_skin("cube")
	assert_eq(CharacterSkins.next_unlocked("orb", s), "cube")

func test_build_token_has_mesh() -> void:
	var t := CharacterSkins.build_token("cube")
	assert_true(t != null)
	assert_true(t.get_node_or_null("SkinMesh") != null, "token has a skin mesh")
	t.free()
