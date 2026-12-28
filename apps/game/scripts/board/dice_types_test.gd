# DiceTypes + BoardState dice loadout — catalog shape, progress-gated unlocks,
# selection guard, and persistence round-trip.
extends TestBase

func _state() -> BoardState:
	return BoardState.new_player(BoardModel.melody_meadow())

func test_catalog_shapes() -> void:
	for d in DiceTypes.CATALOG:
		assert_eq(DiceTypes.faces_for(d.id).size(), 6, "6 faces: %s" % d.id)
		assert_true(DiceTypes.count_for(d.id) >= 1, "count>=1: %s" % d.id)
	assert_eq(DiceTypes.by_id("nope").id, "standard", "unknown id → default")

func test_standard_is_classic_2d6() -> void:
	assert_eq(DiceTypes.count_for("standard"), 2, "two dice")
	var f: Array = DiceTypes.faces_for("standard")
	f.sort()
	assert_eq(f, [1, 2, 3, 4, 5, 6], "classic faces 1..6")

func test_unlocks_scale_with_completions() -> void:
	var s := _state()
	assert_true(DiceTypes.is_unlocked("standard", s), "standard always unlocked")
	assert_false(DiceTypes.is_unlocked("swift", s), "swift needs 1 board")
	s.completed_board_ids = [10]
	assert_true(DiceTypes.is_unlocked("swift", s), "swift after 1")
	assert_false(DiceTypes.is_unlocked("lucky", s), "lucky needs 2")
	s.completed_board_ids = [10, 11, 12, 13, 14]
	assert_true(DiceTypes.is_unlocked("mega", s), "mega after 5")

func test_refresh_adds_newly_unlocked() -> void:
	var s := _state()
	s.completed_board_ids = [1, 2]
	var gained := DiceTypes.refresh(s)
	assert_true(gained.has("swift") and gained.has("lucky"), "swift + lucky unlocked")
	assert_true(s.is_dice_unlocked("lucky"), "lucky in state")
	assert_false(s.is_dice_unlocked("mega"), "mega still locked")

func test_select_requires_unlock() -> void:
	var s := _state()
	assert_false(s.select_dice("mega"), "locked dice refused")
	assert_eq(s.selected_dice, "standard", "selection unchanged")
	s.unlock_dice("lucky")
	assert_true(s.select_dice("lucky"), "unlocked dice equips")
	assert_eq(s.selected_dice, "lucky", "selection updated")

func test_persistence_round_trip() -> void:
	var s := _state()
	s.unlock_dice("lucky")
	s.select_dice("lucky")
	var s2 := BoardState.from_dict(s.to_dict(), BoardModel.melody_meadow())
	assert_eq(s2.selected_dice, "lucky", "selected_dice persists")
	assert_true(s2.is_dice_unlocked("lucky"), "unlocked_dice persists")

func test_from_dict_defaults_safe() -> void:
	var s := BoardState.from_dict({}, BoardModel.melody_meadow())
	assert_eq(s.selected_dice, "standard", "defaults to standard")
	assert_true(s.is_dice_unlocked("standard"), "standard always present")

func test_new_dice_unlock_thresholds() -> void:
	var s := _state()
	for id in ["even", "arc", "chaos"]:
		assert_false(DiceTypes.is_unlocked(id, s), "%s locked at start" % id)
	s.completed_board_ids = [1, 2, 3, 4]
	assert_true(DiceTypes.is_unlocked("even", s), "even after 4 boards")
	assert_false(DiceTypes.is_unlocked("arc", s), "arc needs 6")
	s.completed_board_ids = [1, 2, 3, 4, 5, 6, 7, 8]
	assert_true(DiceTypes.is_unlocked("arc", s), "arc after 6")
	assert_true(DiceTypes.is_unlocked("chaos", s), "chaos after 8")
