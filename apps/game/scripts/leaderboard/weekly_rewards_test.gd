# Weekly leaderboard reward tiers + week math.
extends TestBase

func test_week_id_advances_weekly() -> void:
	var w0 := WeeklyRewards.week_id(WeeklyRewards.ANCHOR_UNIX + 10)
	var w1 := WeeklyRewards.week_id(WeeklyRewards.ANCHOR_UNIX + WeeklyRewards.WEEK_SECONDS + 10)
	assert_eq(w0, 0, "anchor week is 0")
	assert_eq(w1, 1, "a week later is week 1")

func test_seconds_left_in_range() -> void:
	var s := WeeklyRewards.seconds_left(WeeklyRewards.ANCHOR_UNIX + 100)
	assert_true(s > 0 and s <= WeeklyRewards.WEEK_SECONDS, "within the week window")
	assert_eq(s, WeeklyRewards.WEEK_SECONDS - 100, "counts down from week start")

func test_reward_tiers_decrease_with_rank() -> void:
	var first := WeeklyRewards.reward_for_rank(1)
	var top10 := WeeklyRewards.reward_for_rank(5)
	var top100 := WeeklyRewards.reward_for_rank(80)
	assert_true(first.coins > top10.coins and top10.coins > top100.coins, "higher rank → more coins")
	assert_true(bool(first.exclusive_card), "champion gets an exclusive card")
	assert_eq(String(first.pack_kind), "legendary", "champion gets a legendary pack")
	assert_true(first.packs >= 1 and top100.packs >= 1, "all ranked players get a pack")

func test_unranked_earns_nothing() -> void:
	var r := WeeklyRewards.reward_for_rank(0)
	assert_eq(r.coins, 0)
	assert_eq(r.dice, 0)
	assert_eq(r.packs, 0)

func test_claim_log() -> void:
	var claimed: Array = [3, 5]
	assert_true(WeeklyRewards.is_claimed(claimed, 3))
	assert_false(WeeklyRewards.is_claimed(claimed, 4))
