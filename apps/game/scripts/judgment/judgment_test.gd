# judgment_test.gd — the Judge's hit->judgment mapping and auto-miss expiry are
# pure functions of (notes, JudgmentWindows, song time) and tested headlessly,
# with no renderer or audio (SPEC §5, §23: "Test gameplay timing separately from
# rendering").
#
# Feeds synthetic hits at known signed offsets from a note's time and asserts the
# exact judgment class at every window boundary, plus nearest-note selection,
# single-consume, lane isolation, configurable windows, and auto-miss.
extends TestBase

const JudgeScript := preload("res://scripts/judgment/judge.gd")

# --- fixtures --------------------------------------------------------------

# Builds an in-memory chart from [[t_ms, lane], ...] tap notes (sorted ascending
# as the chart contract requires).
func _make_chart(notes_spec: Array) -> Chart:
	var c := Chart.new()
	c.lanes = 4
	c.audio_duration_ms = 60000
	var notes: Array[ChartNote] = []
	for spec in notes_spec:
		var n := ChartNote.new()
		n.t_ms = spec[0]
		n.lane = spec[1]
		n.kind = NoteKind.TAP
		notes.append(n)
	c.notes = notes
	c.note_count = notes.size()
	return c

# A fresh, armed Judge instance (standalone — not in the tree, so SignalBus is
# skipped and judging is pure).
func _fresh(notes_spec: Array, windows: JudgmentWindows = null):
	var j = JudgeScript.new()
	j.setup(_make_chart(notes_spec), windows)
	return j

# --- boundary tests: Perfect -----------------------------------------------

func test_exact_hit_is_perfect() -> void:
	var r := _fresh([[1000, 0]]).judge_hit(0, 1000.0)
	assert_eq(r["judgment"], JudgmentWindows.Judgment.PERFECT)
	assert_eq(r["note_index"], 0)
	assert_almost_eq(r["delta_ms"], 0.0)

func test_perfect_boundary_inclusive_both_sides() -> void:
	# e == perfect_ms (25) is still PERFECT, late and early.
	assert_eq(_fresh([[1000, 0]]).judge_hit(0, 1025.0)["judgment"], JudgmentWindows.Judgment.PERFECT)
	assert_eq(_fresh([[1000, 0]]).judge_hit(0, 975.0)["judgment"], JudgmentWindows.Judgment.PERFECT)

func test_just_past_perfect_is_great() -> void:
	var r := _fresh([[1000, 0]]).judge_hit(0, 1026.0)
	assert_eq(r["judgment"], JudgmentWindows.Judgment.GREAT)
	assert_almost_eq(r["delta_ms"], 26.0)

# --- boundary tests: Great / Good ------------------------------------------

func test_great_boundary() -> void:
	assert_eq(_fresh([[1000, 0]]).judge_hit(0, 1055.0)["judgment"], JudgmentWindows.Judgment.GREAT)
	assert_eq(_fresh([[1000, 0]]).judge_hit(0, 1056.0)["judgment"], JudgmentWindows.Judgment.GOOD)

func test_good_boundary_late() -> void:
	# e == good_ms (95) is the last accepted hit; one ms later consumes nothing.
	assert_eq(_fresh([[1000, 0]]).judge_hit(0, 1095.0)["judgment"], JudgmentWindows.Judgment.GOOD)
	var miss := _fresh([[1000, 0]]).judge_hit(0, 1096.0)
	assert_eq(miss["judgment"], JudgmentWindows.Judgment.NONE)
	assert_eq(miss["note_index"], -1)

func test_good_boundary_early() -> void:
	assert_eq(_fresh([[1000, 0]]).judge_hit(0, 905.0)["judgment"], JudgmentWindows.Judgment.GOOD)
	assert_eq(_fresh([[1000, 0]]).judge_hit(0, 904.0)["note_index"], -1)

# --- selection / consumption -----------------------------------------------

func test_nearest_note_in_lane_is_chosen() -> void:
	# Two notes in lane 0: a tap at 1030 is closer to 1040 (|-10|) than 1000 (|30|).
	var j = _fresh([[1000, 0], [1040, 0]])
	var r := j.judge_hit(0, 1030.0)
	assert_eq(r["note_index"], 1)
	assert_almost_eq(r["delta_ms"], -10.0)
	assert_eq(r["judgment"], JudgmentWindows.Judgment.PERFECT)

func test_note_consumed_only_once() -> void:
	var j = _fresh([[1000, 0]])
	assert_eq(j.judge_hit(0, 1000.0)["note_index"], 0)
	var second := j.judge_hit(0, 1000.0)
	assert_eq(second["note_index"], -1, "a consumed note must not be judged twice")
	assert_eq(second["judgment"], JudgmentWindows.Judgment.NONE)

func test_second_hit_falls_through_to_next_note() -> void:
	# Two near-coincident notes: two taps should consume both, nearest-first.
	var j = _fresh([[1000, 0], [1030, 0]])
	assert_eq(j.judge_hit(0, 1000.0)["note_index"], 0)
	var r2 := j.judge_hit(0, 1030.0)
	assert_eq(r2["note_index"], 1)

# --- lane isolation / bounds -----------------------------------------------

func test_hit_only_matches_its_own_lane() -> void:
	var j = _fresh([[1000, 0]])
	assert_eq(j.judge_hit(1, 1000.0)["note_index"], -1, "a lane-1 tap must not consume a lane-0 note")
	# The lane-0 note is still available.
	assert_eq(j.judge_hit(0, 1000.0)["note_index"], 0)

func test_out_of_range_lane_is_none() -> void:
	var j = _fresh([[1000, 0]])
	assert_eq(j.judge_hit(-1, 1000.0)["note_index"], -1)
	assert_eq(j.judge_hit(99, 1000.0)["note_index"], -1)

# --- configurable + calibration-aware windows ------------------------------

func test_windows_are_configurable() -> void:
	var w := JudgmentWindows.new()
	w.perfect_ms = 10.0
	w.great_ms = 20.0
	w.good_ms = 30.0
	w.miss_ms = 60.0
	# e = 15 would be PERFECT under defaults (25) but is GREAT under this set.
	assert_eq(_fresh([[1000, 0]], w).judge_hit(0, 1015.0)["judgment"], JudgmentWindows.Judgment.GREAT)
	# e = 35 is outside this acceptance (good=30) -> nothing consumed.
	assert_eq(_fresh([[1000, 0]], w).judge_hit(0, 1035.0)["note_index"], -1)

# --- signals ---------------------------------------------------------------

func test_note_judged_signal_fires_on_hit() -> void:
	var j = _fresh([[1000, 0]])
	var seen: Array = []
	j.note_judged.connect(func(lane, judgment, delta, idx): seen.append([lane, judgment, delta, idx]))
	j.judge_hit(0, 1010.0)
	assert_eq(seen.size(), 1)
	assert_eq(seen[0][0], 0)
	assert_eq(seen[0][1], JudgmentWindows.Judgment.PERFECT)
	assert_almost_eq(seen[0][2], 10.0)
	assert_eq(seen[0][3], 0)

func test_no_signal_when_nothing_in_range() -> void:
	var j = _fresh([[1000, 0]])
	var seen: Array = []
	j.note_judged.connect(func(_l, _ju, _d, _i): seen.append(true))
	j.judge_hit(0, 5000.0) # far away, no eligible note
	assert_eq(seen.size(), 0)

# --- auto-miss expiry ------------------------------------------------------

func test_auto_miss_fires_only_past_miss_window() -> void:
	var j = _fresh([[1000, 0]])
	var missed: Array = []
	j.note_missed.connect(func(lane, idx): missed.append([lane, idx]))
	# miss_ms default 140 -> threshold is t_ms + 140 = 1140, strictly greater.
	j.process_time(1100.0)
	assert_eq(missed.size(), 0, "note still alive before the miss window")
	j.process_time(1140.0)
	assert_eq(missed.size(), 0, "exactly at t+miss is not yet a miss")
	j.process_time(1141.0)
	assert_eq(missed.size(), 1, "note expires once past t+miss")
	assert_eq(missed[0][0], 0)
	assert_eq(missed[0][1], 0)

func test_missed_note_cannot_be_hit_afterward() -> void:
	var j = _fresh([[1000, 0]])
	j.process_time(2000.0) # well past the miss window -> auto-missed
	assert_eq(j.judge_hit(0, 2000.0)["note_index"], -1)

func test_hit_note_is_not_auto_missed() -> void:
	var j = _fresh([[1000, 0]])
	assert_eq(j.judge_hit(0, 1000.0)["note_index"], 0)
	var missed: Array = []
	j.note_missed.connect(func(_l, _i): missed.append(true))
	j.process_time(5000.0)
	assert_eq(missed.size(), 0, "an already-hit note must never be auto-missed")

func test_auto_miss_is_per_lane_and_ordered() -> void:
	# Notes in different lanes; advancing time past both expires both exactly once.
	var j = _fresh([[1000, 0], [1200, 2]])
	var missed: Array = []
	j.note_missed.connect(func(lane, idx): missed.append([lane, idx]))
	j.process_time(1141.0)
	assert_eq(missed.size(), 1, "only the lane-0 note has passed its window")
	assert_eq(missed[0][0], 0)
	j.process_time(1400.0)
	assert_eq(missed.size(), 2, "now the lane-2 note has passed too")
	assert_eq(missed[1][0], 2)
	assert_eq(missed[1][1], 1)
