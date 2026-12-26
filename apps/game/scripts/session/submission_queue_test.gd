# submission_queue_test.gd — the durable ranked-submission retry queue
# (SPEC §16 "queued/retried", §20, §23). Pure: no tree, no network. Exercises
# write-before-send persistence, idempotent dedupe by session_id, lossless
# reconstruction of the on-wire body, and durability across a reload.
extends TestBase

const TEST_PATH := "user://test_ranked_submission_queue.json"

func before_each() -> void:
	_delete_file()

func after_each() -> void:
	_delete_file()

func _delete_file() -> void:
	if FileAccess.file_exists(TEST_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_PATH))
		# user:// may not globalize on all platforms; also try the res-relative remove.
		var d := DirAccess.open("user://")
		if d != null and d.file_exists("test_ranked_submission_queue.json"):
			d.remove("test_ranked_submission_queue.json")

func _submission(session_id: String, taps: Array, summary: Dictionary) -> ScoreDTO.Submission:
	var sub := ScoreDTO.Submission.new()
	sub.session_id = session_id
	sub.input_events = []
	for t in taps:
		sub.input_events.append(ScoreDTO.TapEvent.make(t[0], t[1]))
	sub.client_reported = ScoreDTO.ClientReportedScore.from_summary(summary)
	return sub

func _summary() -> Dictionary:
	return {
		"score": 942310, "accuracy": 0.961, "max_combo": 418, "grade": "S",
		"full_combo": false, "perfect_play": false,
		"counts": {"perfect": 300, "great": 100, "good": 18, "miss": 0},
	}

func test_starts_empty() -> void:
	var q := SubmissionQueue.new(TEST_PATH)
	assert_true(q.is_empty())
	assert_eq(q.size(), 0)

func test_enqueue_persists_and_reads_back() -> void:
	var q := SubmissionQueue.new(TEST_PATH)
	var ok := q.enqueue(_submission("s1", [[0, 1000], [1, 2000]], _summary()))
	assert_true(ok, "enqueue accepted")
	assert_eq(q.size(), 1)
	assert_true(q.has("s1"))
	var dicts := q.pending_dicts()
	assert_eq(dicts[0]["session_id"], "s1")
	assert_eq(dicts[0]["input_events"][1], {"lane": 1, "t_ms": 2000}, "wire tap shape")
	assert_eq(dicts[0]["client_reported"]["score"], 942310)
	assert_eq(dicts[0]["client_reported"]["grade"], "S")

func test_enqueue_null_or_sessionless_is_rejected() -> void:
	var q := SubmissionQueue.new(TEST_PATH)
	assert_false(q.enqueue(null), "null submission rejected")
	assert_false(q.enqueue(_submission("", [[0, 1]], _summary())), "no session id rejected")
	assert_eq(q.size(), 0)

func test_dedupe_by_session_id_replaces_not_duplicates() -> void:
	var q := SubmissionQueue.new(TEST_PATH)
	q.enqueue(_submission("s1", [[0, 1000]], _summary()))
	q.enqueue(_submission("s1", [[0, 1000], [2, 3000]], _summary()))  # same session, more taps
	assert_eq(q.size(), 1, "re-enqueue of the same session replaces its entry")
	assert_eq(q.pending_dicts()[0]["input_events"].size(), 2, "the latest body wins")

func test_fifo_order_preserved() -> void:
	var q := SubmissionQueue.new(TEST_PATH)
	q.enqueue(_submission("s1", [[0, 1]], _summary()))
	q.enqueue(_submission("s2", [[1, 2]], _summary()))
	q.enqueue(_submission("s3", [[2, 3]], _summary()))
	var dicts := q.pending_dicts()
	assert_eq(dicts[0]["session_id"], "s1")
	assert_eq(dicts[1]["session_id"], "s2")
	assert_eq(dicts[2]["session_id"], "s3")

func test_remove_is_idempotent() -> void:
	var q := SubmissionQueue.new(TEST_PATH)
	q.enqueue(_submission("s1", [[0, 1]], _summary()))
	q.enqueue(_submission("s2", [[1, 2]], _summary()))
	q.remove("s1")
	assert_false(q.has("s1"))
	assert_eq(q.size(), 1)
	q.remove("s1")  # no-op, no crash
	assert_eq(q.size(), 1)

func test_durable_across_reload() -> void:
	var q := SubmissionQueue.new(TEST_PATH)
	q.enqueue(_submission("s1", [[0, 1000], [3, -8]], _summary()))
	q.enqueue(_submission("s2", [[1, 2000]], _summary()))
	# A fresh instance on the same path reloads what was persisted (restart sim).
	var q2 := SubmissionQueue.new(TEST_PATH)
	assert_eq(q2.size(), 2, "entries survive a restart (write-before-send durability)")
	assert_true(q2.has("s1"))
	assert_true(q2.has("s2"))

func test_pending_submissions_reconstructs_losslessly() -> void:
	var q := SubmissionQueue.new(TEST_PATH)
	q.enqueue(_submission("s1", [[0, 1000], [3, -8]], _summary()))
	var subs := q.pending_submissions()
	assert_eq(subs.size(), 1)
	var sub: ScoreDTO.Submission = subs[0]
	assert_eq(sub.session_id, "s1")
	assert_eq(sub.input_events.size(), 2)
	# Byte-identical to the original wire body (what would have been POSTed).
	var body := sub.to_dict()
	assert_eq(body["input_events"][0], {"lane": 0, "t_ms": 1000})
	assert_eq(body["input_events"][1], {"lane": 3, "t_ms": -8})
	assert_eq(body["client_reported"]["score"], 942310)
	assert_eq(body["client_reported"]["max_combo"], 418)
	assert_eq(body["client_reported"]["judgment_counts"], {"perfect": 300, "great": 100, "good": 18, "miss": 0})

func test_clear_empties_and_persists() -> void:
	var q := SubmissionQueue.new(TEST_PATH)
	q.enqueue(_submission("s1", [[0, 1]], _summary()))
	q.clear()
	assert_true(q.is_empty())
	var q2 := SubmissionQueue.new(TEST_PATH)
	assert_true(q2.is_empty(), "clear persisted")
