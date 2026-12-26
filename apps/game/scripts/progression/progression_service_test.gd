# progression_service_test.gd — the game-side progression facade (SPEC §9/§23).
# Exercises the typed reads against the OFFLINE Api (fixture-served) and the
# READ-ONLY award parse. The service is read-only by design: it has no method
# that grants XP / sets rank / awards stars (server-authoritative — SPEC §9/§16).
extends TestBase

func before_each() -> void:
	Api.set_offline(true)
	Api.offline_backend().reset()
	Api._clear_session()

func after_each() -> void:
	Api._clear_session()
	Api.set_offline(false)

func test_fetch_me_parses_server_state() -> void:
	await Api.sign_in("dev_player", "password12")
	var svc := ProgressionService.new()
	var resp: ProgressionDTO.ProgressionResponse = await svc.fetch_me()
	assert_not_null(resp, "progression fetched")
	assert_eq(resp.state.rank, "pulse")
	assert_eq(resp.state.level, 10)
	assert_true(svc.last_was_fixture(), "offline read labelled as fixture")

func test_fetch_me_without_session_fails_cleanly() -> void:
	var svc := ProgressionService.new()
	var resp = await svc.fetch_me()
	assert_null(resp, "no session → null, not a crash")
	assert_eq(svc.last_code(), "unauthorized")

func test_fetch_achievements_and_challenges() -> void:
	var svc := ProgressionService.new()
	var ach: ProgressionDTO.AchievementsResponse = await svc.fetch_achievements()
	assert_not_null(ach)
	assert_eq(ach.total_count, 4)
	var ch: ProgressionDTO.ChallengesResponse = await svc.fetch_challenges()
	assert_not_null(ch)
	assert_eq(ch.daily.size(), 1)
	assert_eq(ch.weekly.size(), 1)

func test_parse_award_reads_server_result() -> void:
	# The award rides back inside a submit_score response; the service only parses.
	var submission := {
		"outcome": "accepted",
		"progression_award": {
			"submission_id": "sub1", "xp_awarded": 320,
			"leveled_up": true, "previous_level": 9, "new_level": 10,
			"new_rank": "pulse", "chart_stars": 3, "stars_delta": 1,
			"state": {"xp": 14000, "level": 10, "rank": "pulse"},
		},
	}
	var award := ProgressionService.parse_award(submission)
	assert_not_null(award)
	assert_eq(award.xp_awarded, 320)
	assert_true(award.leveled_up)
	assert_eq(award.new_rank, "pulse")

func test_parse_award_null_when_no_award() -> void:
	# A flagged submission (SPEC §16) carries no award — nothing is granted.
	var award := ProgressionService.parse_award({"outcome": "flagged"})
	assert_null(award, "no award on a submission without progression_award")

func test_display_helpers_match_curve() -> void:
	assert_eq(ProgressionService.level_for_xp(14000), 10)
	assert_eq(ProgressionService.rank_for_level(10), "pulse")
	assert_almost_eq(ProgressionService.level_progress(14000), 500.0 / 2311.0, 0.0001)

func test_service_has_no_write_method() -> void:
	var svc := ProgressionService.new()
	for m in svc.get_method_list():
		var n: String = m.get("name", "")
		assert_false(n.begins_with("grant") or n.begins_with("set_xp") or n.begins_with("add_stars"),
			"progression service exposes no write (%s)" % n)
