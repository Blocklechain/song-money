# Board reward/cost rules (World Board §5/§7/§14): grade→dice, tile coins,
# landmark upgrade costs, and board completion.
extends TestBase

func test_splus_full_combo_first_equals_15() -> void:
	# The spec's worked example: S+ (all-perfect) + full combo + first = 15.
	var r := BoardEconomy.dice_for_result("S", true, true, true)
	assert_eq(r.base, 10)
	assert_eq(r.total, 15)

func test_dice_by_grade_replaces_base() -> void:
	assert_eq(BoardEconomy.dice_for_result("S", false, false, false).total, 7)
	assert_eq(BoardEconomy.dice_for_result("A", false, false, false).total, 5)
	assert_eq(BoardEconomy.dice_for_result("B", false, false, false).total, 4)
	assert_eq(BoardEconomy.dice_for_result("C", false, false, false).total, 3)
	assert_eq(BoardEconomy.dice_for_result("D", false, false, false).total, 3)

func test_bonuses_stack_on_base() -> void:
	assert_eq(BoardEconomy.dice_for_result("D", false, false, true).total, 5, "completion + first")
	assert_eq(BoardEconomy.dice_for_result("A", false, true, false).total, 8, "A + full combo")

func test_coin_reward_scales_with_multiplier() -> void:
	assert_eq(BoardEconomy.coin_reward("coins_large", 1), 480)
	assert_eq(BoardEconomy.coin_reward("coins_large", 5), 2400)
	assert_eq(BoardEconomy.coin_reward("jackpot", 1), 1800)
	assert_eq(BoardEconomy.coin_reward("dice", 1), 0, "dice tiles pay dice, not coins")

func test_landmark_costs() -> void:
	var b := BoardModel.melody_meadow()
	var lm := b.landmark_by_id("starter_stage") as BoardModel.LandmarkDef
	assert_eq(BoardEconomy.landmark_upgrade_cost(lm, 0), 80)
	assert_eq(BoardEconomy.landmark_upgrade_cost(lm, lm.max_level), -1, "maxed → no cost")
	assert_true(BoardEconomy.landmark_remaining_cost(lm, 0)
		> BoardEconomy.landmark_remaining_cost(lm, 3), "more remaining from level 0")

func test_board_completion_requires_maxed_and_final_challenge() -> void:
	var b := BoardModel.melody_meadow()
	var levels := {}
	assert_false(BoardEconomy.is_board_complete(b, levels, true), "nothing built yet")
	assert_eq(BoardEconomy.completion_fraction(b, levels), 0.0)
	for lm in b.landmarks:
		levels[(lm as BoardModel.LandmarkDef).id] = 5
	assert_false(BoardEconomy.is_board_complete(b, levels, false), "final challenge not cleared")
	assert_true(BoardEconomy.is_board_complete(b, levels, true))
	assert_eq(BoardEconomy.completion_fraction(b, levels), 1.0)
