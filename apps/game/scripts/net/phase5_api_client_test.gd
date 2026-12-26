# phase5_api_client_test.gd — the Phase-5 ApiClient progression reads (SPEC
# §9/§23). Progression/achievements/challenges are READ-ONLY on the client
# (awards are server-side on accepted submissions, SPEC §9/§16); there is no
# client write endpoint. Reads are served from bundled fixtures offline (labelled
# Source.FIXTURE); /progression/me still requires a signed-in session.
extends TestBase

func before_each() -> void:
	Api.set_offline(true)
	Api.offline_backend().reset()
	Api._clear_session()

func after_each() -> void:
	Api._clear_session()
	Api.set_offline(false)

func test_progression_me_requires_auth() -> void:
	var res = await Api.get_progression()
	assert_false(res.ok, "own progression needs a session")
	assert_eq(res.code, "unauthorized")

func test_progression_me_served_from_fixture() -> void:
	await Api.sign_in("dev_player", "password12")
	var res = await Api.get_progression()
	assert_true(res.ok, "signed-in progression read works offline")
	assert_eq(res.source, ApiResult.Source.FIXTURE, "labelled Source.FIXTURE")
	assert_eq(res.data["state"]["rank"], "pulse")
	assert_eq(res.data["state"]["level"], 10)

func test_player_progression_public_no_auth() -> void:
	# A public profile's progression must not require a session (SPEC §2C).
	assert_false(Api.is_signed_in())
	var res = await Api.get_player_progression("dev_player")
	assert_true(res.ok)
	assert_eq(res.source, ApiResult.Source.FIXTURE)

func test_achievements_served_from_fixture() -> void:
	var res = await Api.get_achievements()
	assert_true(res.ok, "achievements read works offline without auth")
	assert_eq(res.source, ApiResult.Source.FIXTURE)
	assert_eq(res.data["total_count"], 4)
	assert_eq(res.data["achievements"].size(), 4)

func test_challenges_served_from_fixture() -> void:
	var res = await Api.get_challenges()
	assert_true(res.ok)
	assert_eq(res.source, ApiResult.Source.FIXTURE)
	assert_eq(res.data["daily"].size(), 1)
	assert_eq(res.data["weekly"].size(), 1)

# The client exposes NO write path for progression (no grant/set method) — the
# only mutation of XP/stars/ranks is the server award on an accepted submission.
func test_no_client_progression_write_method() -> void:
	for m in Api.get_method_list():
		var n: String = m.get("name", "")
		assert_false(n.begins_with("set_progression") or n.begins_with("grant_xp") or n.begins_with("award_"),
			"no client-side progression write endpoint (%s)" % n)
