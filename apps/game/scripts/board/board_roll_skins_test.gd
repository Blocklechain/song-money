# The split roll (spend + apply, used by the 3D-dice UI) and the character-skin
# state on BoardState.
extends TestBase

func _fresh() -> BoardState:
	return BoardState.new_player(BoardModel.melody_meadow())

func test_spend_roll_then_apply_steps() -> void:
	var s := _fresh()
	var before := s.dice
	assert_true(s.spend_roll(1), "a charge is available")
	assert_eq(s.dice, before - 1, "x1 spends one charge")
	var plan := s.apply_steps(7)
	assert_eq(plan.steps, 7)
	assert_eq(plan.to, 7 % s.board.tile_count)
	assert_eq(s.position, plan.to, "token advanced by the dice sum")

func test_spend_roll_blocked_without_dice() -> void:
	var s := _fresh()
	s.dice = 0
	assert_false(s.spend_roll(1))

func test_apply_steps_loops_around() -> void:
	var s := _fresh()
	s.position = s.board.tile_count - 2
	var plan := s.apply_steps(5)
	assert_eq(plan.to, (s.board.tile_count - 2 + 5) % s.board.tile_count)

func test_skin_unlock_and_select() -> void:
	var s := _fresh()
	assert_true(s.is_skin_unlocked("orb"))
	assert_false(s.select_skin("cube"), "cannot select a locked skin")
	assert_true(s.unlock_skin("cube"))
	assert_true(s.select_skin("cube"))
	assert_eq(s.selected_skin, "cube")

func test_skins_survive_serialisation() -> void:
	var s := _fresh()
	s.unlock_skin("cube")
	s.select_skin("cube")
	var r := BoardState.from_dict(s.to_dict(), s.board)
	assert_eq(r.selected_skin, "cube")
	assert_true(r.is_skin_unlocked("cube"))
	assert_true(r.is_skin_unlocked("orb"), "orb is always present")
