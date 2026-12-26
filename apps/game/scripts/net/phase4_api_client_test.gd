# phase4_api_client_test.gd — exercises the Phase-4 ApiClient additions (ranked
# sessions, score submission, leaderboard reads) in OFFLINE/FIXTURE mode (SPEC
# §23). Ranked WRITES must be refused offline (never fabricate a ranked result —
# SPEC §16); public reads are served from bundled fixtures (labelled FIXTURE).
# Offline calls resolve synchronously so `await` completes within the test call.
extends TestBase

func before_each() -> void:
	Api.set_offline(true)
	Api.offline_backend().reset()
	Api._clear_session()

func after_each() -> void:
	Api._clear_session()
	Api.set_offline(false)

# --- ranked writes: refused offline, auth required -------------------------
func test_open_ranked_session_requires_auth() -> void:
	var res = await Api.open_ranked_session("11111111-1111-4111-8111-111111111111", "hard", 1)
	assert_false(res.ok, "ranked session needs a session")
	assert_eq(res.code, "unauthorized")

func test_open_ranked_session_refused_offline() -> void:
	await Api.sign_in("dev_player", "password12")
	var res = await Api.open_ranked_session("11111111-1111-4111-8111-111111111111", "hard", 1)
	assert_false(res.ok, "ranked session needs a live server (SPEC §16)")
	assert_eq(res.code, "unprocessable")
	assert_eq(res.source, ApiResult.Source.CLIENT, "refused client-side, never reached a server")

func test_submit_score_refused_offline() -> void:
	await Api.sign_in("dev_player", "password12")
	var res = await Api.submit_score("ssssssss-0001-4sss-8sss-ssssssssssss",
		[{"lane": 0, "t_ms": 1000}], {"score": 1, "accuracy": 1.0, "max_combo": 1, "grade": "S"})
	assert_false(res.ok, "ranked submission is recomputed server-side (SPEC §16)")
	assert_eq(res.code, "unprocessable")
	assert_eq(res.source, ApiResult.Source.CLIENT)

func test_submit_score_requires_auth() -> void:
	var res = await Api.submit_score("ssssssss-0001-4sss-8sss-ssssssssssss", [], {})
	assert_false(res.ok)
	assert_eq(res.code, "unauthorized")

# --- public reads: served from fixtures offline (labelled FIXTURE) ---------
func test_leaderboard_served_from_fixture() -> void:
	var res = await Api.get_leaderboard(LeaderboardDTO.build_query({"scope": "global"}))
	assert_true(res.ok, "public leaderboard read works offline")
	assert_eq(res.source, ApiResult.Source.FIXTURE, "labelled Source.FIXTURE")
	assert_eq(res.data["entries"].size(), 3)

func test_player_profile_served_from_fixture() -> void:
	var res = await Api.get_player_profile("dev_player")
	assert_true(res.ok)
	assert_eq(res.source, ApiResult.Source.FIXTURE)
	assert_eq(res.data["handle"], "dev_player")

func test_shareable_result_served_from_fixture() -> void:
	var res = await Api.get_shareable_result("bbbbbbbb-0001-4bbb-8bbb-bbbbbbbbbbbb")
	assert_true(res.ok)
	assert_eq(res.source, ApiResult.Source.FIXTURE)
	assert_eq(res.data["grade"], "S")

func test_leaderboard_reads_need_no_auth() -> void:
	# The boards power a public website; reads must not require a session.
	assert_false(Api.is_signed_in())
	var res = await Api.get_leaderboard({})
	assert_true(res.ok, "public read with no session")
