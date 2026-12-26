# session_recorder_test.gd — the Phase-4 ranked INPUT RECORDER (SPEC §16/§23).
# Pure: no tree, no network. Verifies the record seam captures the ordered tap
# log, honours the lifecycle, binds a server session, and assembles a submission.
extends TestBase

func _rec() -> SessionRecorder:
	return SessionRecorder.new()

func test_idle_until_begin() -> void:
	var r := _rec()
	assert_false(r.is_recording(), "fresh recorder is idle")
	r.record(0, 1000.0)  # no-op while idle
	assert_eq(r.event_count(), 0, "taps before begin are dropped")

func test_records_taps_in_order() -> void:
	var r := _rec()
	r.begin({"song_id": "song_x", "difficulty": "easy"})
	assert_true(r.is_recording())
	r.record(2, 1000.4)   # rounds to 1000
	r.record(0, 1500.6)   # rounds to 1501
	r.record(3, -8.0)     # pre-roll tap may be negative
	assert_eq(r.event_count(), 3)
	var dicts := r.events_as_dicts()
	assert_eq(dicts[0], {"lane": 2, "t_ms": 1000}, "first tap, time rounded to int")
	assert_eq(dicts[1], {"lane": 0, "t_ms": 1501})
	assert_eq(dicts[2], {"lane": 3, "t_ms": -8})

func test_begin_clears_previous_buffer() -> void:
	var r := _rec()
	r.begin({})
	r.record(0, 100.0)
	r.begin({})  # a restart re-arms with a clean buffer
	assert_eq(r.event_count(), 0, "re-begin discards the prior attempt")

func test_finish_keeps_buffer_clear_discards() -> void:
	var r := _rec()
	r.begin({})
	r.record(1, 200.0)
	r.finish()
	assert_false(r.is_recording(), "finish stops recording")
	assert_eq(r.event_count(), 1, "finish keeps the buffer for submission")
	r.record(1, 300.0)
	assert_eq(r.event_count(), 1, "no recording after finish")
	r.clear()
	assert_eq(r.event_count(), 0, "clear discards the buffer")
	assert_false(r.has_session())

func test_overflow_is_capped() -> void:
	var r := _rec()
	r.begin({})
	# Push just past the cap without allocating 50k objects in the test: shim the
	# internal buffer to one-below-cap, then two more records.
	for i in range(SessionRecorder.MAX_EVENTS):
		r._events.append(ScoreDTO.TapEvent.make(0, i))
	assert_eq(r.event_count(), SessionRecorder.MAX_EVENTS)
	r.record(0, 999999.0)
	assert_eq(r.event_count(), SessionRecorder.MAX_EVENTS, "capped at MAX_EVENTS")
	assert_true(r.overflowed(), "overflow flagged (server would flag input_flood)")

func test_bind_session_and_build_submission() -> void:
	var r := _rec()
	r.begin({"song_id": "11111111-1111-4111-8111-111111111111", "difficulty": "hard"})
	assert_false(r.has_session(), "no session bound yet")
	assert_null(r.build_submission({}), "cannot submit an unranked capture")

	var session := SessionDTO.RankedSession.new()
	session.session_id = "ssssssss-0001-4sss-8sss-ssssssssssss"
	session.chart_id = "c1111111-0003-4111-8111-111111111111"
	session.chart_content_hash = "abcd" .repeat(16)
	session.note_count = 540
	session.max_score = 1000000
	session.chart_version = 2
	r.bind_session(session)
	assert_true(r.has_session())
	assert_eq(r.session_id(), "ssssssss-0001-4sss-8sss-ssssssssssss")
	assert_eq(r.binding()["note_count"], 540, "bind_session pins the server chart identity")
	assert_eq(r.binding()["chart_version"], 2)

	r.record(0, 1000.0)
	r.record(1, 2000.0)
	var summary := {
		"score": 942310, "accuracy": 0.961, "max_combo": 418, "grade": "S",
		"full_combo": false, "perfect_play": false,
		"counts": {"perfect": 300, "great": 100, "good": 18, "miss": 0},
	}
	var sub := r.build_submission(summary)
	assert_not_null(sub, "ranked capture builds a submission")
	assert_eq(sub.session_id, "ssssssss-0001-4sss-8sss-ssssssssssss")
	assert_eq(sub.input_events.size(), 2, "the recorded taps")
	assert_eq(sub.client_reported.score, 942310, "client-reported result attached (comparison only)")
	var body := sub.to_dict()
	assert_eq(body["input_events"][1], {"lane": 1, "t_ms": 2000})
	assert_eq(body["client_reported"]["grade"], "S")
