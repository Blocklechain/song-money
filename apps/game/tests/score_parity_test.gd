# score_parity_test.gd — the Godot half of the Phase-4 cross-language score
# parity guarantee (SPEC §16, §23), runnable inside the normal headless suite
# (res://tests/run_tests.gd) so the client engine is pinned to docs/SCORING.md on
# every CI run, independent of the Node/pytest orchestrator.
#
# It loads the SAME canonical fixture the server runner uses
# (tests/fixtures/phase4/parity_cases.json) and asserts the REAL Judge +
# ScoreKeeper (via ScoreParityReplay) reduce each recorded tap stream to the
# hand-derived `expected` score / accuracy / grade / combo / judgment-counts. The
# companion test test_e2e_phase4_parity.py then asserts the server recompute
# produces byte-identical results, closing the loop (SPEC §21 acceptance).
extends TestBase

const ScoreParityReplay := preload("res://tests/score_parity_replay.gd")

var _fixture: Dictionary = {}
var _chart: Chart = null

func before_each() -> void:
	_fixture = {}
	_chart = null
	var path := _fixture_path()
	if not FileAccess.file_exists(path):
		fail("parity fixture not found at %s (expected repo tests/fixtures/phase4)" % path)
		return
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		fail("parity fixture is not valid JSON: %s" % path)
		return
	_fixture = json.data
	var res := ChartLoader.from_dict(_fixture["chart"])
	if not res["ok"]:
		fail("parity fixture chart invalid: %s" % res["error"])
		return
	_chart = res["chart"]

# The fixture lives at the monorepo root (shared with services/api + pytest), two
# levels up from the Godot project dir (apps/game).
func _fixture_path() -> String:
	var project_dir := ProjectSettings.globalize_path("res://")
	var repo_root := project_dir.path_join("../..").simplify_path()
	return repo_root.path_join("tests/fixtures/phase4/parity_cases.json")

func test_fixture_chart_is_byte_valid() -> void:
	assert_not_null(_chart, "fixture chart must load + validate")
	if _chart == null:
		return
	# The fixture carries a REAL canonical content hash (64 lowercase hex).
	assert_eq(_chart.note_count, 6)
	assert_eq(_chart.notes.size(), 6)
	assert_eq(_chart.max_score, 1000000)

func test_every_case_matches_hand_derived_expected() -> void:
	if _chart == null:
		fail("no chart; see before_each failure")
		return
	for case in _fixture["cases"]:
		var name := String(case["name"])
		var got := ScoreParityReplay.score_stream(_chart, case["input_events"])
		var want: Dictionary = case["expected"]
		assert_eq(got["score"], int(want["score"]), "%s: score" % name)
		assert_eq(got["grade"], String(want["grade"]), "%s: grade" % name)
		assert_eq(got["max_combo"], int(want["max_combo"]), "%s: max_combo" % name)
		assert_eq(got["full_combo"], bool(want["full_combo"]), "%s: full_combo" % name)
		assert_eq(got["perfect_play"], bool(want["perfect_play"]), "%s: perfect_play" % name)
		assert_almost_eq(got["accuracy"], float(want["accuracy"]), 1e-9, "%s: accuracy" % name)
		var wj: Dictionary = want["judgments"]
		var gj: Dictionary = got["judgments"]
		for k in ["perfect", "great", "good", "miss"]:
			assert_eq(gj[k], int(wj[k]), "%s: judgments.%s" % [name, k])
