# Pure logic for the 3 musical event mini-games.
extends TestBase

func test_echo_sequence_deterministic_and_in_range() -> void:
	var a := EventMiniGame.echo_sequence(123, 5)
	var b := EventMiniGame.echo_sequence(123, 5)
	assert_eq(a, b, "same seed → same melody")
	assert_eq(a.size(), 5)
	for v in a:
		assert_true(int(v) >= 0 and int(v) < 4, "pad in range")

func test_echo_scoring() -> void:
	var seq := [0, 1, 2, 3]
	assert_eq(EventMiniGame.echo_score(seq, [0, 1, 2, 3]), 1.0)
	assert_true(abs(EventMiniGame.echo_score(seq, [0, 1]) - 0.5) < 0.001)
	assert_eq(EventMiniGame.echo_correct_prefix(seq, [0, 9, 2]), 1, "stops at first wrong note")
	assert_eq(EventMiniGame.echo_score([], []), 0.0)

func test_beat_times_and_score() -> void:
	var beats := EventMiniGame.beat_times(4, 500.0)
	assert_eq(beats, [0.0, 500.0, 1000.0, 1500.0])
	assert_true(EventMiniGame.beat_score(beats, [0.0, 500.0, 1000.0, 1500.0], 180.0) > 0.99, "perfect taps")
	assert_eq(EventMiniGame.beat_score(beats, [], 180.0), 0.0, "no taps → 0")
	# every tap 300ms off (beyond the 180ms window) → 0
	assert_true(EventMiniGame.beat_score(beats, [300.0, 800.0, 1300.0, 1800.0], 180.0) < 0.2)

func test_pitch_rounds_and_score() -> void:
	var rounds := EventMiniGame.pitch_rounds(99, 3, 3)
	assert_eq(rounds.size(), 3)
	var all_correct := []
	for r in rounds:
		assert_eq((r["choices"] as Array).size(), 3, "3 choices")
		var ans := int(r["answer"])
		assert_true(ans >= 0 and ans < 3, "answer indexes a choice")
		all_correct.append(ans)
	assert_eq(EventMiniGame.pitch_score(rounds, all_correct), 1.0)
	assert_true(EventMiniGame.pitch_score(rounds, [99, 99, 99]) < 1.0)

func test_reward_tiers() -> void:
	assert_eq(int(EventMiniGame.reward(1, 0.0)["dice"]), 0, "poor play → no dice")
	assert_eq(int(EventMiniGame.reward(1, 1.0)["dice"]), 2, "great play → 2 dice")
	assert_eq(int(EventMiniGame.reward(2, 0.6)["dice"]), 1, "ok play → 1 die")
	assert_eq(int(EventMiniGame.reward(3, 1.0)["coins"]), 150, "full score pays full coins")
	assert_eq(int(EventMiniGame.reward(1, 0.5)["coins"]), 70, "coins scale with score")
