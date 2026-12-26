# ranked_session_client_test.gd — the Phase-4 RANKED-PLAY COORDINATOR
# (SPEC §16/§21/§23). Drives a scripted playthrough through the real
# SessionRecorder + a fake SessionService and asserts:
#   * a well-formed {lane, t_ms} event stream is recorded;
#   * the POST /scores payload matches the contract shape exactly;
#   * the AUTHORITATIVE server result (not the client's claimed score) is applied;
#   * offline / failed submit degrades gracefully — the local result is kept and
#     the submission is queued, then retried successfully on flush;
#   * a session that cannot be opened (or a chart mismatch) degrades to UNRANKED.
#
# Pure: no tree, no live network. The fake SessionService returns canned DTOs
# synchronously, so `await` completes in-call (same pattern as the offline
# ApiClient the other Phase-4 tests use).
extends TestBase

const QUEUE_PATH := "user://test_ranked_client_queue.json"

# --- a fake SessionService: captures calls, returns canned/typed DTOs ---------
class FakeSessions:
	extends SessionService
	var open_calls: Array = []
	var submit_calls: Array = []        # the ScoreDTO.Submission objects passed in
	var open_result: SessionDTO.RankedSession = null
	var submit_result: ScoreDTO.SubmissionResult = null
	var code: String = ""
	var err: String = ""

	func open(song_id: String, difficulty: String, chart_version: int) -> SessionDTO.RankedSession:
		open_calls.append({"song_id": song_id, "difficulty": difficulty, "chart_version": chart_version})
		return open_result

	func submit(submission: ScoreDTO.Submission) -> ScoreDTO.SubmissionResult:
		submit_calls.append(submission)
		return submit_result

	func last_error() -> String:
		return err

	func last_code() -> String:
		return code

# --- fixtures ----------------------------------------------------------------
func before_each() -> void:
	_delete_queue()

func after_each() -> void:
	_delete_queue()

func _delete_queue() -> void:
	var d := DirAccess.open("user://")
	if d != null and d.file_exists("test_ranked_client_queue.json"):
		d.remove("test_ranked_client_queue.json")

func _chart() -> Chart:
	var c := Chart.new()
	c.chart_id = "c1111111-0003-4111-8111-111111111111"
	c.song_id = "11111111-1111-4111-8111-111111111111"
	c.difficulty = Difficulty.HARD
	c.chart_version = 2
	c.content_hash = "abcd".repeat(16)
	c.note_count = 6
	c.max_score = 1000000
	return c

func _session_for(chart: Chart) -> SessionDTO.RankedSession:
	var s := SessionDTO.RankedSession.new()
	s.session_id = "ssssssss-0001-4sss-8sss-ssssssssssss"
	s.user_id = "uuuuuuuu-0001-4uuu-8uuu-uuuuuuuuuuuu"
	s.song_id = chart.song_id
	s.chart_id = chart.chart_id
	s.difficulty = chart.difficulty
	s.chart_version = chart.chart_version
	s.chart_content_hash = chart.content_hash
	s.note_count = chart.note_count
	s.max_score = chart.max_score
	s.status = SessionDTO.STATUS_OPEN
	return s

# A canned AUTHORITATIVE server result, parsed from a server-shaped dict so the
# from_dict path is exercised. The server score (917500) deliberately differs
# from the client's claimed score (below) to prove ranking uses the server value.
func _server_result(session_id: String) -> ScoreDTO.SubmissionResult:
	return ScoreDTO.SubmissionResult.from_dict({
		"submission_id": "bbbbbbbb-0001-4bbb-8bbb-bbbbbbbbbbbb",
		"session_id": session_id,
		"outcome": "accepted",
		"score": 917500,
		"accuracy": 0.94,
		"grade": "A",
		"max_combo": 5,
		"full_combo": false,
		"perfect_play": false,
		"judgment_counts": {"perfect": 4, "great": 1, "good": 0, "miss": 1},
		"rank": 3,
		"personal_best": true,
		"suspicious_reasons": [],
		"created_at": "2026-12-26T00:00:00Z",
	})

# The client's own result (ScoreKeeper.result()-shaped) — carried for comparison
# only. Its score is HIGHER than the server's, so a test that read this value for
# ranking would be wrong.
func _client_summary() -> Dictionary:
	return {
		"score": 999999, "accuracy": 0.99, "max_combo": 6, "grade": "S",
		"full_combo": true, "perfect_play": false,
		"counts": {"perfect": 5, "great": 1, "good": 0, "miss": 0},
	}

# The scripted tap stream fed during "play" (lane, Conductor song-time ms).
const SCRIPT_TAPS := [[0, 500], [1, 980], [2, 1510], [0, 2000], [3, 2480], [1, 2990]]

func _play(recorder: SessionRecorder) -> void:
	for t in SCRIPT_TAPS:
		recorder.record(t[0], float(t[1]))

# --- the happy-path scripted playthrough -------------------------------------
func test_scripted_playthrough_submits_contract_payload_and_applies_server_result() -> void:
	var chart := _chart()
	var fake := FakeSessions.new()
	fake.open_result = _session_for(chart)
	fake.submit_result = _server_result("ssssssss-0001-4sss-8sss-ssssssssssss")
	var ranked := RankedSessionClient.new(fake, SubmissionQueue.new(QUEUE_PATH))

	# GameFlow arms the recording on COUNTDOWN (binding = the active chart).
	var recorder := SessionRecorder.new()
	recorder.begin({
		"song_id": chart.song_id, "difficulty": chart.difficulty,
		"chart_id": chart.chart_id, "chart_version": chart.chart_version,
		"content_hash": chart.content_hash, "note_count": chart.note_count,
		"max_score": chart.max_score,
	})

	# Play start → open + bind the ranked session.
	var started := {"session": null}
	ranked.ranked_started.connect(func(s): started["session"] = s)
	var session = await ranked.start(chart.song_id, chart.difficulty, chart.chart_version, chart, recorder)
	assert_not_null(session, "ranked session opened")
	assert_true(ranked.is_ranked())
	assert_eq(ranked.disposition(), RankedSessionClient.DISPOSITION_RANKED)
	assert_eq(fake.open_calls[0], {"song_id": chart.song_id, "difficulty": "hard", "chart_version": 2},
		"open bound to (song, difficulty, chart_version)")
	assert_eq(started["session"].session_id, "ssssssss-0001-4sss-8sss-ssssssssssss", "ranked_started fired")
	assert_true(recorder.has_session(), "server session bound onto the armed recording")

	# Play — record a well-formed tap stream.
	_play(recorder)
	recorder.finish()  # COMPLETE keeps the buffer
	assert_eq(recorder.event_count(), SCRIPT_TAPS.size())
	var ev := recorder.events_as_dicts()
	assert_eq(ev[0], {"lane": 0, "t_ms": 500}, "first tap well-formed")
	assert_eq(ev[5], {"lane": 1, "t_ms": 2990}, "last tap well-formed")

	# Completion → submit + apply the authoritative result.
	var received := {"result": null}
	ranked.result_received.connect(func(r): received["result"] = r)
	var result = await ranked.complete(recorder, _client_summary())

	# The POST /scores payload matches the contract shape EXACTLY.
	assert_eq(fake.submit_calls.size(), 1, "submitted once (no per-note network)")
	var body: Dictionary = fake.submit_calls[0].to_dict()
	assert_eq(body["session_id"], "ssssssss-0001-4sss-8sss-ssssssssssss")
	assert_eq(body["input_events"].size(), 6)
	assert_eq(body["input_events"][0], {"lane": 0, "t_ms": 500})
	assert_eq(body["input_events"][4], {"lane": 3, "t_ms": 2480})
	assert_eq(body["client_reported"]["score"], 999999, "client score carried (comparison only)")
	assert_eq(body["client_reported"]["grade"], "S")
	assert_eq(body["client_reported"]["judgment_counts"], {"perfect": 5, "great": 1, "good": 0, "miss": 0})
	# The exact contract keys, nothing extra.
	assert_eq(body.keys().size(), 3, "submission body = {session_id, input_events, client_reported}")

	# The AUTHORITATIVE server result is applied — NOT the client's claimed score.
	assert_not_null(result, "server result returned")
	assert_eq(ranked.disposition(), RankedSessionClient.DISPOSITION_ACCEPTED)
	assert_eq(result.score, 917500, "ranking uses the SERVER-recomputed score, not the client's 999999")
	assert_eq(result.grade, "A", "server grade applied over the client's claimed S")
	assert_true(result.is_accepted())
	assert_eq(result.rank, 3)
	assert_true(result.personal_best)
	assert_eq(ranked.last_result().score, 917500)
	assert_eq(received["result"].score, 917500, "result_received fired with the authoritative result")
	# Success drops it from the durable retry queue (write-before-send settled).
	assert_eq(ranked.pending_count(), 0, "accepted submission removed from the retry queue")

# --- a flagged result is surfaced as hidden-pending-review -------------------
func test_flagged_result_is_applied_as_flagged() -> void:
	var chart := _chart()
	var fake := FakeSessions.new()
	fake.open_result = _session_for(chart)
	var flagged := _server_result("ssssssss-0001-4sss-8sss-ssssssssssss")
	flagged.outcome = ScoreDTO.OUTCOME_FLAGGED
	flagged.suspicious_reasons = [ScoreDTO.REASON_SCORE_MISMATCH]
	fake.submit_result = flagged
	var ranked := RankedSessionClient.new(fake, SubmissionQueue.new(QUEUE_PATH))
	var recorder := SessionRecorder.new()
	recorder.begin({})
	await ranked.start(chart.song_id, chart.difficulty, chart.chart_version, chart, recorder)
	_play(recorder)
	var result = await ranked.complete(recorder, _client_summary())
	assert_not_null(result)
	assert_true(result.is_flagged())
	assert_eq(ranked.disposition(), RankedSessionClient.DISPOSITION_FLAGGED)
	assert_eq(ranked.pending_count(), 0, "a flagged (but recorded) result is still settled, not re-queued")

# --- offline / failed submit → deferred + queued, local result kept ----------
func test_failed_submit_is_deferred_and_queued_then_retried() -> void:
	var chart := _chart()
	var fake := FakeSessions.new()
	fake.open_result = _session_for(chart)
	fake.submit_result = null          # simulate offline / timeout on submit
	fake.code = "unprocessable"
	fake.err = "offline"
	var ranked := RankedSessionClient.new(fake, SubmissionQueue.new(QUEUE_PATH))
	var recorder := SessionRecorder.new()
	recorder.begin({})
	await ranked.start(chart.song_id, chart.difficulty, chart.chart_version, chart, recorder)
	_play(recorder)

	var deferred := {"sid": ""}
	ranked.submission_deferred.connect(func(sid): deferred["sid"] = sid)
	var result = await ranked.complete(recorder, _client_summary())
	assert_null(result, "no authoritative result yet (submit failed)")
	assert_eq(ranked.disposition(), RankedSessionClient.DISPOSITION_DEFERRED)
	assert_eq(deferred["sid"], "ssssssss-0001-4sss-8sss-ssssssssssss", "submission_deferred fired")
	assert_eq(ranked.pending_count(), 1, "the submission is queued for retry (write-before-send)")

	# It persisted — a fresh queue on the same path still has it (restart sim).
	assert_true(SubmissionQueue.new(QUEUE_PATH).has("ssssssss-0001-4sss-8sss-ssssssssssss"))

	# On reconnect: the server now accepts it → flush applies the result + drains.
	fake.submit_result = _server_result("ssssssss-0001-4sss-8sss-ssssssssssss")
	var applied = await ranked.flush_pending()
	assert_eq(applied.size(), 1, "the queued submission is retried and accepted")
	assert_eq(applied[0].score, 917500)
	assert_eq(ranked.pending_count(), 0, "queue drained after a successful retry")

# --- could-not-open → UNRANKED (play still proceeds) -------------------------
func test_open_failure_degrades_to_unranked() -> void:
	var chart := _chart()
	var fake := FakeSessions.new()
	fake.open_result = null            # offline / not signed in / 409 stale version
	fake.code = "unauthorized"
	fake.err = "sign in to play ranked"
	var ranked := RankedSessionClient.new(fake, SubmissionQueue.new(QUEUE_PATH))
	var recorder := SessionRecorder.new()
	recorder.begin({})

	var unavailable := {"code": ""}
	ranked.ranked_unavailable.connect(func(code, _m): unavailable["code"] = code)
	var session = await ranked.start(chart.song_id, chart.difficulty, chart.chart_version, chart, recorder)
	assert_null(session, "no ranked session")
	assert_false(ranked.is_ranked())
	assert_eq(ranked.disposition(), RankedSessionClient.DISPOSITION_UNRANKED)
	assert_eq(unavailable["code"], "unauthorized", "ranked_unavailable surfaced the reason")
	assert_false(recorder.has_session(), "recorder left unbound — the attempt is casual")

	# A casual attempt completes with a local result and nothing to submit.
	_play(recorder)
	var result = await ranked.complete(recorder, _client_summary())
	assert_null(result, "nothing ranked to submit")
	assert_eq(ranked.disposition(), RankedSessionClient.DISPOSITION_UNRANKED)
	assert_eq(fake.submit_calls.size(), 0, "no submit for a casual attempt")
	assert_eq(ranked.pending_count(), 0, "nothing queued for a casual attempt")

# --- chart-version/content mismatch → UNRANKED (integrity guard) -------------
func test_chart_mismatch_degrades_to_unranked() -> void:
	var chart := _chart()
	var fake := FakeSessions.new()
	var session := _session_for(chart)
	session.note_count = chart.note_count + 7   # server pinned a DIFFERENT chart
	fake.open_result = session
	var ranked := RankedSessionClient.new(fake, SubmissionQueue.new(QUEUE_PATH))
	var recorder := SessionRecorder.new()
	recorder.begin({})
	var unavailable := {"code": ""}
	ranked.ranked_unavailable.connect(func(code, _m): unavailable["code"] = code)
	var opened = await ranked.start(chart.song_id, chart.difficulty, chart.chart_version, chart, recorder)
	assert_null(opened, "a mismatched pinned chart is refused (SPEC §16)")
	assert_eq(ranked.disposition(), RankedSessionClient.DISPOSITION_UNRANKED)
	assert_eq(unavailable["code"], "chart_mismatch")
	assert_false(recorder.has_session(), "recorder not bound to a chart the player did not play")

# --- real SessionService + offline ApiClient: start never throws, degrades ---
func test_real_service_offline_degrades_to_unranked() -> void:
	Api.set_offline(true)
	Api.offline_backend().reset()
	Api._clear_session()
	var ranked := RankedSessionClient.new(SessionService.new(), SubmissionQueue.new(QUEUE_PATH))
	var recorder := SessionRecorder.new()
	recorder.begin({})
	# Not signed in + offline: the real ApiClient refuses ranked writes (never
	# fabricates a session). The coordinator must degrade, not crash.
	var session = await ranked.start("11111111-1111-4111-8111-111111111111", "hard", 1, _chart(), recorder)
	assert_null(session, "offline ranked start degrades to unranked")
	assert_eq(ranked.disposition(), RankedSessionClient.DISPOSITION_UNRANKED)
	assert_false(recorder.has_session())
	Api._clear_session()
	Api.set_offline(false)
