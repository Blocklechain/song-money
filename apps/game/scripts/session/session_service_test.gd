# session_service_test.gd — the SessionService facade (SPEC §16/§23). In
# OFFLINE/FIXTURE mode ranked writes are refused by the ApiClient, so the facade
# surfaces a labelled error and never fabricates a session/score. Offline calls
# resolve synchronously (await completes in-call).
extends TestBase

var _svc: SessionService

func before_each() -> void:
	_svc = SessionService.new()
	Api.set_offline(true)
	Api.offline_backend().reset()
	Api._clear_session()

func after_each() -> void:
	Api._clear_session()
	Api.set_offline(false)

func test_open_requires_auth() -> void:
	var s = await _svc.open("11111111-1111-4111-8111-111111111111", "hard", 1)
	assert_null(s, "no session opened without auth")
	assert_eq(_svc.last_code(), "unauthorized")

func test_open_refused_offline_with_labelled_error() -> void:
	await Api.sign_in("dev_player", "password12")
	var s = await _svc.open("11111111-1111-4111-8111-111111111111", "hard", 1)
	assert_null(s, "ranked session needs a live server (SPEC §16)")
	assert_eq(_svc.last_code(), "unprocessable")
	assert_ne(_svc.last_error(), "", "a human-readable reason is surfaced")

func test_submit_null_submission_is_rejected() -> void:
	var r = await _svc.submit(null)
	assert_null(r)
	assert_eq(_svc.last_code(), "unprocessable")

func test_submit_recording_without_session_is_rejected() -> void:
	var rec := SessionRecorder.new()
	rec.begin({"song_id": "song_x"})  # no server session bound
	rec.record(0, 1000.0)
	var r = await _svc.submit_recording(rec, {"score": 1, "grade": "S"})
	assert_null(r, "an unranked capture cannot be submitted")
	assert_eq(_svc.last_code(), "unprocessable")
