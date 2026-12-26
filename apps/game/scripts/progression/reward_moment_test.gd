# reward_moment_test.gd — the PURE results reward MAPPING (SPEC §3/§4/§9/§23).
# Asserts a server ProgressionAwardResult maps to the right ordered celebration
# beats, that a flagged submission (no award) and a zero award produce nothing,
# and that a duplicate replay is reported honestly with NO reward (SPEC §9/§16 —
# never a fabricated/pay-to-win reward). This is the logic the results overlay
# renders; it needs no SceneTree.
extends TestBase

const K := preload("res://scripts/progression/reward_moment.gd")

# A full accepted award: XP + stars + level-up + rank-up + 1 achievement +
# 1 completed challenge (+ 1 advanced-not-complete that must stay quiet).
func _full_award() -> ProgressionDTO.ProgressionAwardResult:
	return ProgressionDTO.ProgressionAwardResult.from_dict({
		"submission_id": "sub1",
		"duplicate": false,
		"xp_awarded": 320,
		"xp_breakdown": {"base": 200, "full_combo_bonus": 60, "first_clear_bonus": 60, "total": 320},
		"leveled_up": true, "previous_level": 9, "new_level": 10,
		"rank_changed": true, "previous_rank": "rookie", "new_rank": "pulse",
		"stars_delta": 1, "chart_stars": 3,
		"state": {"xp": 14000, "level": 10, "rank": "pulse"},
		"achievements_unlocked": [
			{"code": "combo_king", "title": "Combo King", "category": "skill", "reward_xp": 50},
		],
		"challenges_advanced": [
			{"challenge_id": "d1", "period": "daily", "completed": true, "reward_xp": 100},
			{"challenge_id": "w1", "period": "weekly", "completed": false, "reward_xp": 500},
		],
	})

func test_full_award_maps_to_ordered_moments() -> void:
	var moments := K.from_award(_full_award())
	# XP → stars → level-up → rank-up → achievement → completed challenge.
	assert_eq(moments.size(), 6, "six celebration beats")
	assert_eq(moments[0].kind, K.KIND_XP)
	assert_eq(moments[1].kind, K.KIND_STARS)
	assert_eq(moments[2].kind, K.KIND_LEVEL_UP)
	assert_eq(moments[3].kind, K.KIND_RANK_UP)
	assert_eq(moments[4].kind, K.KIND_ACHIEVEMENT)
	assert_eq(moments[5].kind, K.KIND_CHALLENGE)

func test_moment_values_reflect_server() -> void:
	var moments := K.from_award(_full_award())
	assert_eq(moments[0].value, 320, "xp moment carries the server xp_awarded")
	assert_eq(moments[1].value, 3, "stars moment shows chart_stars")
	assert_eq(moments[1].stars_total, ProgressionDTO.MAX_STARS_PER_CHART)
	assert_eq(moments[2].value, 10, "level moment shows new level")
	assert_true(moments[3].title.to_lower().contains("pulse"), "rank moment names the new rank")
	assert_true(moments[3].detail.to_lower().contains("rookie"), "rank moment shows the transition")
	assert_eq(moments[4].value, 50, "achievement moment carries reward xp")
	assert_eq(moments[5].value, 100, "only the COMPLETED challenge is celebrated")

func test_advanced_but_incomplete_challenge_is_quiet() -> void:
	# The weekly challenge advanced but did not complete → no moment for it.
	var moments := K.from_award(_full_award())
	var challenge_moments := 0
	for m in moments:
		if m.kind == K.KIND_CHALLENGE:
			challenge_moments += 1
	assert_eq(challenge_moments, 1, "advanced-not-complete stays off the reward screen")

func test_duplicate_replay_awards_nothing_honestly() -> void:
	var award := ProgressionDTO.ProgressionAwardResult.from_dict({
		"submission_id": "sub1", "duplicate": true, "xp_awarded": 0,
		"state": {"xp": 14000, "level": 10, "rank": "pulse"},
	})
	var moments := K.from_award(award)
	assert_eq(moments.size(), 1, "one honest note, no rewards")
	assert_eq(moments[0].kind, K.KIND_INFO)
	assert_eq(moments[0].value, 0, "duplicate grants nothing")

func test_null_award_is_empty() -> void:
	assert_eq(K.from_award(null).size(), 0, "no award (e.g. flagged) → no moments")

func test_zero_xp_no_changes_is_empty() -> void:
	# An accepted-but-non-awarding edge: nothing to celebrate, no empty "+0 XP".
	var award := ProgressionDTO.ProgressionAwardResult.from_dict({
		"submission_id": "s", "xp_awarded": 0,
		"state": {"xp": 100, "level": 1, "rank": "rookie"},
	})
	assert_eq(K.from_award(award).size(), 0)

func test_xp_only_award() -> void:
	var award := ProgressionDTO.ProgressionAwardResult.from_dict({
		"submission_id": "s", "xp_awarded": 140,
		"xp_breakdown": {"base": 140, "total": 140},
		"state": {"xp": 640, "level": 2, "rank": "rookie"},
	})
	var moments := K.from_award(award)
	assert_eq(moments.size(), 1)
	assert_eq(moments[0].kind, K.KIND_XP)
	assert_eq(moments[0].value, 140)
