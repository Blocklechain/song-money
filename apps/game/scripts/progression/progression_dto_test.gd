# progression_dto_test.gd — the Phase-5 progression math + mirrors (SPEC §9/§23).
# The level curve, its exact inverse, the rank ladder and the star rule are
# ported BYTE-FOR-BYTE from packages/contracts/src/progression.ts; these goldens
# pin that so the client and the server award engine never drift (SPEC §17).
extends TestBase

# --- level curve (xpToReachLevel) ------------------------------------------
func test_xp_to_reach_level_goldens() -> void:
	assert_eq(ProgressionDTO.xp_to_reach_level(1), 0, "level 1 starts at 0 xp")
	assert_eq(ProgressionDTO.xp_to_reach_level(2), 500)
	assert_eq(ProgressionDTO.xp_to_reach_level(3), 1414)
	assert_eq(ProgressionDTO.xp_to_reach_level(4), 2598)
	assert_eq(ProgressionDTO.xp_to_reach_level(10), 13500)
	assert_eq(ProgressionDTO.xp_to_reach_level(11), 15811)
	assert_eq(ProgressionDTO.xp_to_reach_level(100), 492519)

func test_xp_to_reach_level_clamped() -> void:
	# Below 1 and above MAX_LEVEL clamp to the ends.
	assert_eq(ProgressionDTO.xp_to_reach_level(0), 0)
	assert_eq(ProgressionDTO.xp_to_reach_level(200), ProgressionDTO.xp_to_reach_level(100))

# --- exact inverse (levelForXp) --------------------------------------------
func test_level_for_xp_boundaries() -> void:
	assert_eq(ProgressionDTO.level_for_xp(0), 1)
	assert_eq(ProgressionDTO.level_for_xp(499), 1)
	assert_eq(ProgressionDTO.level_for_xp(500), 2)
	assert_eq(ProgressionDTO.level_for_xp(1413), 2)
	assert_eq(ProgressionDTO.level_for_xp(1414), 3)
	assert_eq(ProgressionDTO.level_for_xp(13499), 9)
	assert_eq(ProgressionDTO.level_for_xp(13500), 10)
	assert_eq(ProgressionDTO.level_for_xp(14000), 10)
	assert_eq(ProgressionDTO.level_for_xp(15811), 11)

func test_level_for_xp_is_exact_inverse() -> void:
	# At every threshold, levelForXp(xpToReachLevel(L)) == L (no boundary drift).
	for l in range(1, ProgressionDTO.MAX_LEVEL + 1):
		var at := ProgressionDTO.xp_to_reach_level(l)
		assert_eq(ProgressionDTO.level_for_xp(at), l, "exact inverse at level %d" % l)
		if l > 1:
			assert_eq(ProgressionDTO.level_for_xp(at - 1), l - 1, "one below the floor is the prior level %d" % l)

func test_level_capped_at_max() -> void:
	assert_eq(ProgressionDTO.level_for_xp(999999999), ProgressionDTO.MAX_LEVEL)

# --- rank ladder (rankTierForLevel) ----------------------------------------
func test_rank_tier_for_level() -> void:
	assert_eq(ProgressionDTO.rank_tier_for_level(1), "rookie")
	assert_eq(ProgressionDTO.rank_tier_for_level(9), "rookie")
	assert_eq(ProgressionDTO.rank_tier_for_level(10), "pulse")
	assert_eq(ProgressionDTO.rank_tier_for_level(19), "pulse")
	assert_eq(ProgressionDTO.rank_tier_for_level(20), "rhythm")
	assert_eq(ProgressionDTO.rank_tier_for_level(34), "rhythm")
	assert_eq(ProgressionDTO.rank_tier_for_level(35), "tempo")
	assert_eq(ProgressionDTO.rank_tier_for_level(50), "resonance")
	assert_eq(ProgressionDTO.rank_tier_for_level(65), "harmonic")
	assert_eq(ProgressionDTO.rank_tier_for_level(80), "virtuoso")
	assert_eq(ProgressionDTO.rank_tier_for_level(94), "virtuoso")
	assert_eq(ProgressionDTO.rank_tier_for_level(95), "legend")
	assert_eq(ProgressionDTO.rank_tier_for_level(100), "legend")

func test_rank_tier_for_xp_composes() -> void:
	assert_eq(ProgressionDTO.rank_tier_for_xp(14000), "pulse", "level 10 → pulse")
	assert_eq(ProgressionDTO.rank_tier_for_xp(0), "rookie")

func test_rank_tiers_eight_in_order() -> void:
	assert_eq(ProgressionDTO.RANK_TIERS.size(), 8)
	assert_eq(ProgressionDTO.RANK_TIERS[0], "rookie")
	assert_eq(ProgressionDTO.RANK_TIERS[7], "legend")

# --- stars (starRatingFor) -------------------------------------------------
func test_star_rating() -> void:
	assert_eq(ProgressionDTO.star_rating_for("S", false, false), 3, "S grade → 3")
	assert_eq(ProgressionDTO.star_rating_for("C", false, true), 3, "perfect play → 3")
	assert_eq(ProgressionDTO.star_rating_for("A", false, false), 2, "A → 2")
	assert_eq(ProgressionDTO.star_rating_for("B", false, false), 2, "B → 2")
	assert_eq(ProgressionDTO.star_rating_for("C", true, false), 2, "full combo → 2")
	assert_eq(ProgressionDTO.star_rating_for("C", false, false), 1, "plain clear → 1 (floor)")
	assert_eq(ProgressionDTO.star_rating_for("D", false, false), 1, "D → 1")

# --- xp-into / xp-for level helpers ----------------------------------------
func test_xp_into_and_for_level() -> void:
	# xp 14000 is 500 into level 10 (floor 13500), whose span is 15811-13500=2311.
	assert_eq(ProgressionDTO.xp_into_level(14000), 500)
	assert_eq(ProgressionDTO.xp_for_level(14000), 2311)
	# At max level the span is 0 (nothing further).
	var max_xp := ProgressionDTO.xp_to_reach_level(ProgressionDTO.MAX_LEVEL)
	assert_eq(ProgressionDTO.xp_for_level(max_xp), 0)

# --- DTO mirrors (from_dict) -----------------------------------------------
func test_progression_response_from_dict() -> void:
	var d := {
		"state": {
			"user_id": "u1", "xp": 14000, "level": 10, "rank": "pulse", "stars": 42,
			"totals": {"songs_played": 63, "full_combos": 11, "perfect_plays": 3},
			"updated_at": "2026-12-26T00:00:00.000Z",
		},
		"level_xp_floor": 13500, "next_level_xp": 15811,
		"xp_into_level": 500, "xp_for_level": 2311,
		"song_stars": [{"song_id": "s1", "difficulty": "hard", "stars": 3, "updated_at": "x"}],
	}
	var r := ProgressionDTO.ProgressionResponse.from_dict(d)
	assert_eq(r.state.level, 10)
	assert_eq(r.state.rank, "pulse")
	assert_eq(r.state.totals.songs_played, 63)
	assert_eq(r.next_level_xp, 15811)
	assert_eq(r.song_stars.size(), 1)
	assert_eq(r.song_stars[0].stars, 3)

func test_progression_response_next_level_null_at_max() -> void:
	var r := ProgressionDTO.ProgressionResponse.from_dict({
		"state": {"xp": 0, "level": 100}, "next_level_xp": null,
	})
	assert_eq(r.next_level_xp, -1, "null next_level_xp → -1 sentinel")

func test_achievements_response_from_dict() -> void:
	var r := ProgressionDTO.AchievementsResponse.from_dict({
		"unlocked_count": 1, "total_count": 2,
		"achievements": [
			{"code": "a", "title": "A", "unlocked": true, "unlocked_at": "t", "progress": 1, "target": 1},
			{"code": "b", "title": "B", "unlocked": false, "unlocked_at": null, "progress": 3, "target": 10},
		],
		"catalog": [{"code": "a", "title": "A", "unlock_kind": "first_play", "threshold": 1}],
	})
	assert_eq(r.achievements.size(), 2)
	assert_true(r.achievements[0].unlocked)
	assert_eq(r.achievements[1].unlocked_at, "", "null unlocked_at → empty string")
	assert_almost_eq(r.achievements[1].ratio(), 0.3, 0.001)
	assert_eq(r.catalog[0].unlock_kind, "first_play")

func test_challenges_response_from_dict() -> void:
	var r := ProgressionDTO.ChallengesResponse.from_dict({
		"server_time": "t",
		"daily": [{"challenge": {"id": "d1", "title": "Daily", "target": 3, "reward_xp": 150}, "status": "active", "progress": 1, "target": 3}],
		"weekly": [],
	})
	assert_eq(r.daily.size(), 1)
	assert_eq(r.daily[0].challenge.title, "Daily")
	assert_eq(r.daily[0].progress, 1)
	assert_true(r.weekly.is_empty())

func test_award_result_from_dict() -> void:
	var r := ProgressionDTO.ProgressionAwardResult.from_dict({
		"submission_id": "sub1", "duplicate": false, "xp_awarded": 320,
		"xp_breakdown": {"base": 200, "full_combo_bonus": 60, "total": 320, "multiplier": "full"},
		"leveled_up": true, "previous_level": 9, "new_level": 10,
		"rank_changed": true, "previous_rank": "rookie", "new_rank": "pulse",
		"stars_delta": 1, "chart_stars": 3,
		"state": {"xp": 14000, "level": 10, "rank": "pulse"},
		"achievements_unlocked": [{"code": "x", "title": "X", "reward_xp": 100, "unlocked_at": "t"}],
		"challenges_advanced": [{"challenge_id": "d1", "period": "daily", "progress": 2, "target": 3, "completed": false}],
	})
	assert_eq(r.xp_awarded, 320)
	assert_eq(r.xp_breakdown.total, 320)
	assert_true(r.leveled_up)
	assert_eq(r.new_rank, "pulse")
	assert_eq(r.chart_stars, 3)
	assert_eq(r.achievements_unlocked.size(), 1)
	assert_eq(r.challenges_advanced[0].challenge_id, "d1")
