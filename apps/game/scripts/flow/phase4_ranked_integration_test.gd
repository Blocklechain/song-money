# phase4_ranked_integration_test.gd — proves the RANKED LOOP is actually WIRED
# into the Phase-2 play surface (SPEC §16/§21/§23), closing the gap the verify
# pass found: the RankedSessionClient + ResultPlacementCard existed but were
# referenced nowhere in scenes/game or scripts/results.
#
# Three focused cases, all driving the REAL coordinator (RankedSessionClient),
# REAL SessionRecorder, REAL ResultsScreen + ResultPlacementCard — only the
# NETWORK (SessionService) is faked (canned/typed DTOs returned synchronously, so
# `await` completes in-call), exactly like ranked_session_client_test.gd:
#   1. the coordinator loop end-to-end: open a session → submit the recorded tap
#      stream → apply + RENDER the AUTHORITATIVE server placement (server score,
#      NOT the client's claim);
#   2. the GameScene wiring: play(difficulty) opens a ranked session + binds the
#      GameFlow recorder (the integration that was missing);
#   3. the ResultsScreen seam: show_ranked_placement mounts the authoritative
#      ResultPlacementCard into the results surface.
extends TestBase

const GameScene := preload("res://scenes/game/game.gd")
const ResultsScreenScript := preload("res://scripts/results/results_screen.gd")

const QUEUE_PATH := "user://test_phase4_ranked_integration_queue.json"

# --- a fake SessionService: captures calls, returns canned/typed DTOs ---------
class FakeSessions:
	extends SessionService
	var open_calls: Array = []
	var submit_calls: Array = []
	var open_result: SessionDTO.RankedSession = null
	var submit_result: ScoreDTO.SubmissionResult = null

	func open(song_id: String, difficulty: String, chart_version: int) -> SessionDTO.RankedSession:
		open_calls.append({"song_id": song_id, "difficulty": difficulty, "chart_version": chart_version})
		return open_result

	func submit(submission: ScoreDTO.Submission) -> ScoreDTO.SubmissionResult:
		submit_calls.append(submission)
		return submit_result

	func last_error() -> String:
		return ""

	func last_code() -> String:
		return ""

func before_each() -> void:
	_delete_queue()

func after_each() -> void:
	_delete_queue()

func _delete_queue() -> void:
	var d := DirAccess.open("user://")
	if d != null and d.file_exists("test_phase4_ranked_integration_queue.json"):
		d.remove("test_phase4_ranked_integration_queue.json")

# A session pinned to the SAME identity as the loaded chart (so the client's
# competitive-integrity matches_chart guard passes).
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

# The AUTHORITATIVE server result: score 917500 / rank 3, deliberately DIFFERENT
# from the client's claimed 999999 so applying the client value would be wrong.
func _server_result() -> ScoreDTO.SubmissionResult:
	return ScoreDTO.SubmissionResult.from_dict({
		"submission_id": "bbbbbbbb-0001-4bbb-8bbb-bbbbbbbbbbbb",
		"session_id": "ssssssss-0001-4sss-8sss-ssssssssssss",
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

func _client_summary() -> Dictionary:
	return {
		"score": 999999, "accuracy": 0.99, "max_combo": 6, "grade": "S",
		"full_combo": true, "perfect_play": false,
		"counts": {"perfect": 5, "great": 1, "good": 0, "miss": 0},
	}

const SCRIPT_TAPS := [[0, 500], [1, 980], [2, 1510], [0, 2000], [3, 2480], [1, 2990]]

func _medium_chart() -> Chart:
	var res := ChartLoader.load_from_file("res://assets/fixtures/fixture_medium.json")
	assert_true(res.ok, "fixture_medium chart loads")
	return res.chart if res.ok else null

# --- 1. the coordinator loop renders the authoritative placement -------------
func test_ranked_loop_opens_submits_and_renders_authoritative_placement() -> void:
	var chart := _medium_chart()
	if chart == null:
		return
	var fake := FakeSessions.new()
	fake.open_result = _session_for(chart)
	fake.submit_result = _server_result()
	var ranked := RankedSessionClient.new(fake, SubmissionQueue.new(QUEUE_PATH))

	# play start: open + bind (GameFlow arms the recorder on COUNTDOWN; here we arm
	# it directly as that lifecycle does).
	var recorder := SessionRecorder.new()
	recorder.begin({
		"song_id": chart.song_id, "difficulty": chart.difficulty,
		"chart_id": chart.chart_id, "chart_version": chart.chart_version,
		"content_hash": chart.content_hash, "note_count": chart.note_count,
		"max_score": chart.max_score,
	})
	var session = await ranked.start(chart.song_id, chart.difficulty, chart.chart_version, chart, recorder)
	assert_not_null(session, "ranked session opened")
	assert_eq(fake.open_calls.size(), 1, "exactly one session opened (open once)")
	assert_true(recorder.has_session(), "server session bound onto the armed recording")

	# play: record the stream.
	for t in SCRIPT_TAPS:
		recorder.record(t[0], float(t[1]))
	recorder.finish()

	# completion: submit the recorded stream, apply the authoritative result.
	var result = await ranked.complete(recorder, _client_summary())
	assert_eq(fake.submit_calls.size(), 1, "the recorded stream is submitted once (no per-note network)")
	assert_eq(fake.submit_calls[0].to_dict()["input_events"].size(), SCRIPT_TAPS.size(), "the WHOLE recorded stream is submitted")
	assert_not_null(result, "authoritative result returned")
	assert_eq(result.score, 917500, "ranking uses the SERVER score, not the client's 999999")

	# render: the results placement card shows the AUTHORITATIVE rank, not a
	# client-invented one.
	var card := ResultPlacementCard.new()
	card.bind_submission(result, chart.song_id, "Fixture Track")
	assert_eq(card.rank_text(), "3rd", "authoritative rank #3 rendered on the placement card")

# --- 2. GameScene opens a ranked session on play (the missing wiring) ---------
func test_game_scene_opens_ranked_session_on_play() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		fail("no SceneTree")
		return
	var scene = GameScene.new()
	scene.build()

	var chart := _medium_chart()
	if chart == null:
		scene.free()
		return
	var fake := FakeSessions.new()
	fake.open_result = _session_for(chart)
	fake.submit_result = _server_result()
	# Inject the coordinator BEFORE play so the scene opens the session through it.
	scene.set_ranked_client(RankedSessionClient.new(fake, SubmissionQueue.new(QUEUE_PATH)))

	var started: bool = scene.play(Difficulty.MEDIUM)
	assert_true(started, "play(medium) started the loop")
	# The wiring under test: play() opened a ranked session bound to the loaded
	# chart's (song, difficulty, chart_version), and bound GameFlow's recorder.
	assert_eq(fake.open_calls.size(), 1, "GameScene.play opened a ranked session")
	assert_eq(fake.open_calls[0]["difficulty"], Difficulty.MEDIUM, "session bound to the played difficulty")
	assert_true(GameFlow.recorder.has_session(), "GameFlow recorder bound to the opened session")
	assert_true(scene.ranked_client().is_ranked(), "the attempt is ranked")

	GameFlow.quit_to_menu()
	scene.free()

# --- 3. ResultsScreen mounts the authoritative placement card ----------------
func test_results_screen_mounts_authoritative_placement() -> void:
	var results = ResultsScreenScript.new()
	# No injected `pending`; drive the pure data + UI build headlessly.
	results.data = ResultsData.new()
	results.data.song_title = "Fixture Track"
	results._build_ui()
	assert_null(results.ranked_card(), "no placement before a ranked result is applied")

	results.show_ranked_placement(_server_result(), "Fixture Track")
	assert_not_null(results.ranked_card(), "a ResultPlacementCard is mounted after a ranked result")
	assert_eq(results.ranked_card().rank_text(), "3rd", "the authoritative rank is rendered on the results screen")
	results.free()
