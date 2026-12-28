# play_tokens_test.gd — the play-song token economy on BoardState: a capped
# energy gate (max 5) spent per song play, refilled to full by a rewarded ad.
extends TestBase

func _state() -> BoardState:
	return BoardState.new_player(BoardModel.melody_meadow())

func test_new_player_starts_full() -> void:
	var s := _state()
	assert_eq(s.play_tokens, BoardState.MAX_PLAY_TOKENS, "fresh player has a full tank")
	assert_true(s.can_play_song(), "can play with a full tank")

func test_spend_decrements_and_floors_at_zero() -> void:
	var s := _state()
	for i in BoardState.MAX_PLAY_TOKENS:
		assert_true(s.spend_play_token(), "spend %d succeeds" % i)
	assert_eq(s.play_tokens, 0, "all tokens spent")
	assert_false(s.can_play_song(), "cannot play at zero")
	assert_false(s.spend_play_token(), "spending at zero fails")
	assert_eq(s.play_tokens, 0, "stays at zero (never negative)")

func test_refill_restores_to_max() -> void:
	var s := _state()
	s.spend_play_token(); s.spend_play_token()
	assert_eq(s.play_tokens, BoardState.MAX_PLAY_TOKENS - 2)
	s.refill_play_tokens()
	assert_eq(s.play_tokens, BoardState.MAX_PLAY_TOKENS, "ad refill tops up to max")
	# idempotent — never exceeds max
	s.refill_play_tokens()
	assert_eq(s.play_tokens, BoardState.MAX_PLAY_TOKENS, "refill never overfills")

func test_persists_round_trip() -> void:
	var s := _state()
	s.spend_play_token()
	var b := s.board
	var s2 := BoardState.from_dict(s.to_dict(), b)
	assert_eq(s2.play_tokens, BoardState.MAX_PLAY_TOKENS - 1, "token count survives save/load")

func test_old_save_defaults_to_full() -> void:
	var b := BoardModel.melody_meadow()
	# A pre-feature save dict has no play_tokens key.
	var d := BoardState.new_player(b).to_dict()
	d.erase("play_tokens")
	var s := BoardState.from_dict(d, b)
	assert_eq(s.play_tokens, BoardState.MAX_PLAY_TOKENS, "legacy save gets a full tank")

func test_load_clamps_out_of_range() -> void:
	var b := BoardModel.melody_meadow()
	var d := BoardState.new_player(b).to_dict()
	d["play_tokens"] = 99
	assert_eq(BoardState.from_dict(d, b).play_tokens, BoardState.MAX_PLAY_TOKENS, "clamped down to max")
	d["play_tokens"] = -3
	assert_eq(BoardState.from_dict(d, b).play_tokens, 0, "clamped up to zero")
