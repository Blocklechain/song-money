# The card collection: BoardState ownership/replays/packs + persistence, the
# Emblade challenge + replay reward economy, the generated-song pool, and the
# deterministic pack opener.
extends TestBase

func _fresh() -> BoardState:
	return BoardState.new_player(BoardModel.melody_meadow())

# --- state -----------------------------------------------------------------
func test_unlock_and_own_cards() -> void:
	var s := _fresh()
	assert_false(s.owns_card("emblade_x"))
	assert_true(s.unlock_card("emblade_x"), "newly unlocked")
	assert_true(s.owns_card("emblade_x"))
	assert_false(s.unlock_card("emblade_x"), "already owned → no re-unlock")
	assert_false(s.unlock_card(""), "empty id rejected")

func test_card_plays_and_packs() -> void:
	var s := _fresh()
	assert_eq(s.card_play_count("c1"), 0)
	s.note_card_play("c1")
	s.note_card_play("c1")
	assert_eq(s.card_play_count("c1"), 2)
	s.grant_packs(3)
	assert_eq(s.card_packs, 3)
	assert_true(s.spend_pack())
	assert_eq(s.card_packs, 2)
	s.card_packs = 0
	assert_false(s.spend_pack(), "no packs to spend")

func test_card_state_round_trips() -> void:
	var s := _fresh()
	s.unlock_card("emblade_a")
	s.unlock_card("gen_00001")
	s.note_card_play("emblade_a")
	s.grant_packs(4)
	var r := BoardState.from_dict(s.to_dict(), s.board)
	assert_true(r.owns_card("emblade_a") and r.owns_card("gen_00001"), "owned cards persist")
	assert_eq(r.card_play_count("emblade_a"), 1, "play count persists")
	assert_eq(r.card_packs, 4, "pack count persists")

# --- economy ---------------------------------------------------------------
func test_emblade_reward_is_large_and_scales() -> void:
	var short_r := BoardEconomy.emblade_challenge_reward("A", false, false, 60.0, false)
	var long_r := BoardEconomy.emblade_challenge_reward("A", false, false, 240.0, false)
	assert_true(long_r.coins > short_r.coins, "longer song pays more coins")
	assert_true(long_r.dice > short_r.dice, "longer song pays more dice")
	assert_true(short_r.coins >= 500, "challenge payout is generous")
	assert_true(bool(short_r.card_unlocked), "clearing unlocks the card")
	# First clear + full combo + perfect beats a plain clear of the same song.
	var best := BoardEconomy.emblade_challenge_reward("S", true, true, 240.0, true)
	assert_true(best.coins > long_r.coins and best.dice > long_r.dice, "bonuses stack")

func test_replay_reward_tapers() -> void:
	var first := BoardEconomy.card_replay_reward(0, 120.0)
	var fourth := BoardEconomy.card_replay_reward(3, 120.0)
	assert_true(first.coins > fourth.coins, "replays pay less over time")
	assert_true(fourth.dice >= 1, "but always at least 1 die")

# --- pool + packs ----------------------------------------------------------
func test_generated_pool_present() -> void:
	assert_true(GeneratedCards.count() >= 1)
	assert_true(GeneratedCards.title_for(String(GeneratedCards.all()[0]["id"])) != "")

func test_pack_open_is_deterministic_and_prefers_unowned() -> void:
	var pool: Array = []
	for i in range(20):
		pool.append({"id": "p%d" % i, "title": "P%d" % i, "genre": "x"})
	var a := CardPacks.open("standard", 999, [], pool)
	var b := CardPacks.open("standard", 999, [], pool)
	assert_eq(a, b, "same seed → same pack")
	assert_eq(a.size(), CardPacks.size_for("standard"), "pack size honoured")
	# With most of the pool owned, the opener still fills and favours the unowned.
	var owned: Array = []
	for i in range(18):
		owned.append("p%d" % i)
	var c := CardPacks.open("standard", 7, owned, pool)
	assert_eq(c.size(), CardPacks.size_for("standard"), "never short-changed")
	var fresh := 0
	for id in c:
		if not owned.has(id):
			fresh += 1
	assert_true(fresh >= 2, "the two unowned cards are included")

func test_pack_sizes() -> void:
	assert_true(CardPacks.size_for("legendary") > CardPacks.size_for("starter"))
	assert_eq(CardPacks.size_for("unknown_kind"), CardPacks.size_for("standard"), "unknown → default")
