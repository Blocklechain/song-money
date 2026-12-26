# results_data_test.gd — headless coverage for the results-data mapping
# (SPEC §4 result screen, §23 testable without rendering). Verifies ResultsData
# reads ScoreKeeper's public surface faithfully and that the local personal-best
# slot behaves, plus the PersonalBestStore itself. No renderer / no audio.
extends TestBase

# A minimal stand-in exposing exactly ScoreKeeper's documented public surface,
# so the mapping is exercised without the live autoload.
class FakeScore extends RefCounted:
	var score: int = 0
	var max_combo: int = 0
	var accuracy: float = 1.0
	var counts: Dictionary = {"perfect": 0, "great": 0, "good": 0, "miss": 0}
	var _grade: String = "D"
	var _fc: bool = false
	var _pp: bool = false
	func grade() -> String: return _grade
	func is_full_combo() -> bool: return _fc
	func is_perfect_play() -> bool: return _pp

func _make_chart() -> Chart:
	var c := Chart.new()
	c.chart_id = "chart-abc"
	c.song_id = "song-xyz"
	c.difficulty = Difficulty.MEDIUM
	c.note_count = 100
	c.max_score = 1000000
	return c

func _make_source() -> FakeScore:
	var s := FakeScore.new()
	s.score = 987654
	s.max_combo = 123
	s.accuracy = 0.9743
	s.counts = {"perfect": 80, "great": 12, "good": 5, "miss": 3}
	s._grade = "A"
	s._fc = false
	s._pp = false
	return s

# --- core mapping ----------------------------------------------------------

func test_maps_scorekeeper_fields() -> void:
	var d := ResultsData.from_source(_make_source(), _make_chart(), {"song_title": "Neon Pulse", "song_artist": "VIOLET"}, -1)
	assert_eq(d.score, 987654, "score")
	assert_eq(d.max_combo, 123, "max combo")
	assert_almost_eq(d.accuracy, 0.9743, 0.0001, "accuracy")
	assert_eq(d.grade, "A", "grade")
	assert_eq(d.counts["perfect"], 80)
	assert_eq(d.counts["great"], 12)
	assert_eq(d.counts["good"], 5)
	assert_eq(d.counts["miss"], 3)
	assert_eq(d.total_notes(), 100, "total notes = sum of counts")
	assert_eq(d.chart_id, "chart-abc")
	assert_eq(d.song_id, "song-xyz")
	assert_eq(d.difficulty, Difficulty.MEDIUM)
	assert_eq(d.song_title, "Neon Pulse")
	assert_eq(d.song_artist, "VIOLET")

func test_flags_full_combo_and_perfect_play() -> void:
	var s := _make_source()
	s._fc = true
	s._pp = true
	s.counts = {"perfect": 100, "great": 0, "good": 0, "miss": 0}
	var d := ResultsData.from_source(s, _make_chart(), {}, -1)
	assert_true(d.full_combo, "full combo flag")
	assert_true(d.perfect_play, "perfect play flag")
	assert_eq(d.total_notes(), 100)

func test_accuracy_and_score_text() -> void:
	var d := ResultsData.from_source(_make_source(), _make_chart(), {}, -1)
	assert_eq(d.accuracy_text(), "97.43%", "accuracy %% formatting")
	assert_eq(d.score_text(), "987,654", "thousands grouping")

func test_group_thousands_edges() -> void:
	assert_eq(ResultsData.group_thousands(0), "0")
	assert_eq(ResultsData.group_thousands(5), "5")
	assert_eq(ResultsData.group_thousands(1000), "1,000")
	assert_eq(ResultsData.group_thousands(1234567), "1,234,567")
	assert_eq(ResultsData.group_thousands(-4200), "-4,200")

func test_counts_normalized_from_partial_dict() -> void:
	var s := _make_source()
	s.counts = {"perfect": 7}  # missing keys default to 0
	var d := ResultsData.from_source(s, null, {}, -1)
	assert_eq(d.counts["perfect"], 7)
	assert_eq(d.counts["great"], 0)
	assert_eq(d.counts["good"], 0)
	assert_eq(d.counts["miss"], 0)

func test_null_chart_fallback_title() -> void:
	var d := ResultsData.from_source(_make_source(), null, {}, -1)
	assert_eq(d.song_title, "Unknown Song", "no chart, no meta -> fallback title")
	assert_eq(d.chart_id, "")

func test_accuracy_clamped() -> void:
	var s := _make_source()
	s.accuracy = 1.5
	var d := ResultsData.from_source(s, null, {}, -1)
	assert_almost_eq(d.accuracy, 1.0, 0.0001, "accuracy clamped to 1.0")

# --- personal-best slot (local placeholder) --------------------------------

func test_pb_first_run() -> void:
	var d := ResultsData.from_source(_make_source(), _make_chart(), {}, -1)
	assert_eq(d.previous_best, -1)
	assert_true(d.is_new_best, "first local run counts as a new best")
	assert_eq(d.pb_delta, 0)
	assert_eq(d.previous_best_text(), "—")
	assert_eq(d.pb_delta_text(), "First run")

func test_pb_new_best() -> void:
	var d := ResultsData.from_source(_make_source(), _make_chart(), {}, 900000)
	assert_true(d.is_new_best, "987654 > 900000")
	assert_eq(d.pb_delta, 87654)
	assert_eq(d.previous_best_text(), "900,000")
	assert_eq(d.pb_delta_text(), "+87,654")

func test_pb_not_beaten() -> void:
	var d := ResultsData.from_source(_make_source(), _make_chart(), {}, 1000000)
	assert_false(d.is_new_best, "987654 < 1000000")
	assert_eq(d.pb_delta, -12346)
	assert_eq(d.pb_delta_text(), "-12,346")

# --- PersonalBestStore (local placeholder IO) ------------------------------

func test_personal_best_store_roundtrip() -> void:
	var path := "user://test_pb_%d.json" % (Time.get_ticks_usec())
	var store := PersonalBestStore.new(path)
	assert_eq(store.best_for("c1", Difficulty.EASY), -1, "no prior best")

	var r1 := store.record("c1", Difficulty.EASY, 500)
	assert_true(r1["is_new_best"], "first score is a best")
	assert_eq(r1["previous"], -1)
	assert_eq(store.best_for("c1", Difficulty.EASY), 500)

	var r2 := store.record("c1", Difficulty.EASY, 400)
	assert_false(r2["is_new_best"], "lower score does not beat best")
	assert_eq(store.best_for("c1", Difficulty.EASY), 500, "best unchanged")

	var r3 := store.record("c1", Difficulty.EASY, 900)
	assert_true(r3["is_new_best"], "higher score beats best")
	assert_eq(r3["previous"], 500)
	assert_eq(store.best_for("c1", Difficulty.EASY), 900)

	# Different difficulty on same chart tracks separately.
	assert_eq(store.best_for("c1", Difficulty.HARD), -1, "per-difficulty keying")

	# Persists across a fresh store instance pointed at the same file.
	var reopened := PersonalBestStore.new(path)
	assert_eq(reopened.best_for("c1", Difficulty.EASY), 900, "persisted to disk")

	# Cleanup.
	reopened.clear()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
