# The live board loop (World Board §1/§3/§5/§7): roll spends dice and moves,
# landing credits rewards, songs award dice, coins upgrade landmarks, and state
# round-trips through serialisation.
extends TestBase

func _fresh() -> BoardState:
	return BoardState.new_player(BoardModel.melody_meadow())

func test_new_player_defaults() -> void:
	var s := _fresh()
	assert_eq(s.position, 0)
	assert_eq(s.dice, BoardState.STARTING_DICE)
	assert_eq(s.coins, 0)
	for lm in s.board.landmarks:
		assert_eq(s.landmark_level((lm as BoardModel.LandmarkDef).id), 0)

func test_roll_spends_dice_and_moves() -> void:
	var s := _fresh()
	var before := s.dice
	var plan := s.roll(1)
	assert_false(plan.is_empty(), "a roll with dice succeeds")
	assert_eq(s.dice, before - 1, "x1 spends one charge")
	assert_true(plan.sum >= 2 and plan.sum <= 12)
	assert_eq(plan.to, (plan.from + plan.sum) % s.board.tile_count)
	assert_eq(s.position, plan.to)

func test_roll_blocked_without_dice() -> void:
	var s := _fresh()
	s.dice = 0
	assert_false(s.can_roll(1))
	assert_true(s.roll(1).is_empty(), "no dice → no roll")
	assert_eq(s.position, 0, "position unchanged")

func test_multiplier_spends_more_charges() -> void:
	var s := _fresh()
	s.dice = 20
	s.roll(5)
	assert_eq(s.dice, 15, "x5 spends five charges")

func test_landing_on_a_coin_tile_credits_coins() -> void:
	var s := _fresh()
	var idx := -1
	for t in s.board.tiles:
		if (t as BoardModel.TileDef).type == BoardModel.T_COINS_S:
			idx = (t as BoardModel.TileDef).index
			break
	assert_true(idx >= 0, "board has a small-coin tile")
	s.position = idx
	var r := s.grant_landing(1)
	assert_eq(r.coins, 60)
	assert_eq(s.coins, 60)

func test_song_awards_dice() -> void:
	var s := _fresh()
	var before := s.dice
	var r := s.award_song_dice("S", true, true, true)   # S+ full-combo first = 15
	assert_eq(r.total, 15)
	assert_eq(s.dice, before + 15)

func test_landmark_upgrade_spends_coins_and_caps() -> void:
	var s := _fresh()
	s.coins = 100000
	var id := "starter_stage"
	assert_true(s.can_upgrade(id))
	var up := s.upgrade_landmark(id)
	assert_true(up.ok)
	assert_eq(up.level, 1)
	assert_eq(up.cost, 80)
	assert_eq(s.coins, 100000 - 80)
	# Drive it to max, then it refuses further upgrades.
	while s.can_upgrade(id):
		s.upgrade_landmark(id)
	var def := s.board.landmark_by_id(id) as BoardModel.LandmarkDef
	assert_eq(s.landmark_level(id), def.max_level)
	assert_false(s.upgrade_landmark(id).ok, "maxed landmark cannot upgrade")

func test_upgrade_blocked_when_broke() -> void:
	var s := _fresh()
	s.coins = 10
	assert_false(s.can_upgrade("starter_stage"))
	assert_false(s.upgrade_landmark("starter_stage").ok)

func test_completion_requires_all_maxed_and_final_challenge() -> void:
	var s := _fresh()
	s.coins = 10000000
	for lm in s.board.landmarks:
		var id := (lm as BoardModel.LandmarkDef).id
		while s.can_upgrade(id):
			s.upgrade_landmark(id)
	assert_false(s.is_complete(), "landmarks maxed but final challenge pending")
	assert_eq(s.completion_fraction(), 1.0)
	s.final_challenge_done = true
	assert_true(s.is_complete())
	s.mark_complete()
	assert_true(s.completed_board_ids.has(s.board.board_id))

func test_serialisation_round_trip() -> void:
	var s := _fresh()
	s.coins = 777
	s.dice = 42
	s.position = 5
	s.upgrade_landmark("starter_stage") if s.coins >= 80 else null
	s.final_challenge_done = true
	var restored := BoardState.from_dict(s.to_dict(), s.board)
	assert_eq(restored.coins, s.coins)
	assert_eq(restored.dice, s.dice)
	assert_eq(restored.position, s.position)
	assert_eq(restored.final_challenge_done, true)
	assert_eq(restored.landmark_level("starter_stage"), s.landmark_level("starter_stage"))
