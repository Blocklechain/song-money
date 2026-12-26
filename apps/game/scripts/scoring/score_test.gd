# score_test.gd — ScoreKeeper scoring/combo/accuracy is a deterministic, pure
# fold over judged events, testable headless without a renderer (SPEC §4, §23).
#
# Lives beside the subsystem it covers (scripts/scoring); the runner
# (res://tests/run_tests.gd) discovers every *_test.gd under res://.
extends TestBase

const ScoreKeeperScript := preload("res://scripts/scoring/score_keeper.gd")

# Short aliases for the judgment enum.
const PERFECT := JudgmentWindows.Judgment.PERFECT
const GREAT := JudgmentWindows.Judgment.GREAT
const GOOD := JudgmentWindows.Judgment.GOOD
const MISS := JudgmentWindows.Judgment.MISS

var _keepers: Array = []

func after_each() -> void:
	for k in _keepers:
		if is_instance_valid(k):
			k.free()
	_keepers.clear()

# Fresh, tree-less ScoreKeeper (no SignalBus dependency — SPEC §23).
func _keeper() -> Node:
	var k := ScoreKeeperScript.new()
	_keepers.append(k)
	return k

func _chart(note_count: int, max_score: int) -> Chart:
	var c := Chart.new()
	c.note_count = note_count
	c.max_score = max_score
	return c

func _apply_seq(k: Node, seq: Array) -> void:
	for j in seq:
		k.apply(j)

# ---------------------------------------------------------------------------
# Normalization: a flawless full-combo play earns EXACTLY chart.max_score.
# ---------------------------------------------------------------------------
func test_perfect_full_combo_equals_max_score() -> void:
	var k := _keeper()
	k.reset(_chart(4, 1_000_000))
	_apply_seq(k, [PERFECT, PERFECT, PERFECT, PERFECT])
	assert_eq(k.score, 1_000_000, "perfect full combo normalizes to max_score")
	assert_almost_eq(k.accuracy, 1.0)
	assert_true(k.is_full_combo())
	assert_true(k.is_perfect_play())
	assert_eq(k.grade(), "S")
	assert_eq(k.max_combo, 4)

func test_normalization_tracks_chart_max_score() -> void:
	# Same flawless play against a different denominator yields that denominator.
	var k := _keeper()
	k.reset(_chart(2, 500_000))
	_apply_seq(k, [PERFECT, PERFECT])
	assert_eq(k.score, 500_000, "normalized to the chart's own max_score")

func test_all_miss_scores_zero() -> void:
	var k := _keeper()
	k.reset(_chart(4, 1_000_000))
	_apply_seq(k, [MISS, MISS, MISS, MISS])
	assert_eq(k.score, 0)
	assert_almost_eq(k.accuracy, 0.0)
	assert_false(k.is_full_combo())
	assert_false(k.is_perfect_play())
	assert_eq(k.grade(), "D")
	assert_eq(k.max_combo, 0)

# ---------------------------------------------------------------------------
# Deterministic score for a fixed judgment sequence (hand-computed).
# N=4, max_score=1_000_000, seq = P,P,MISS,P:
#   acc_sum = 3.0  -> acc_component = 3/4 = 0.75
#   runs: [2] broken, then live run [1] -> sum_sq = 2² + 1² = 5
#         combo_component = 5 / 4² = 0.3125
#   fraction = 0.9*0.75 + 0.1*0.3125 = 0.70625  -> score = 706250
# ---------------------------------------------------------------------------
func test_fixed_sequence_is_deterministic_value() -> void:
	var k := _keeper()
	k.reset(_chart(4, 1_000_000))
	_apply_seq(k, [PERFECT, PERFECT, MISS, PERFECT])
	assert_eq(k.score, 706250, "sum-of-squares combo model, hand-computed")
	assert_almost_eq(k.accuracy, 0.75)
	assert_eq(k.combo, 1, "combo is the live run after the break")
	assert_eq(k.max_combo, 2, "max_combo preserved across the break")
	assert_eq(k.counts["perfect"], 3)
	assert_eq(k.counts["miss"], 1)

func test_same_sequence_two_runs_match() -> void:
	var seq := [PERFECT, GREAT, MISS, GOOD, PERFECT, GREAT, MISS, PERFECT]
	var a := _keeper()
	var b := _keeper()
	a.reset(_chart(8, 1_000_000))
	b.reset(_chart(8, 1_000_000))
	_apply_seq(a, seq)
	_apply_seq(b, seq)
	assert_eq(a.score, b.score, "scoring is deterministic")
	assert_almost_eq(a.accuracy, b.accuracy)
	assert_eq(a.grade(), b.grade())
	assert_eq(a.max_combo, b.max_combo)

# ---------------------------------------------------------------------------
# Combo: breaks on a miss, resets to 0, preserves max_combo, re-accumulates.
# ---------------------------------------------------------------------------
func test_combo_resets_on_miss_and_resumes() -> void:
	var k := _keeper()
	k.reset(_chart(6, 1_000_000))
	_apply_seq(k, [PERFECT, PERFECT, PERFECT])
	assert_eq(k.combo, 3)
	assert_eq(k.max_combo, 3)
	k.apply(MISS)
	assert_eq(k.combo, 0, "miss breaks the combo")
	assert_eq(k.max_combo, 3, "max_combo is the historical peak")
	k.apply(PERFECT)
	k.apply(PERFECT)
	assert_eq(k.combo, 2, "combo re-accumulates after a break")
	assert_eq(k.max_combo, 3)

func test_combo_broken_signal_fires_with_peak() -> void:
	var k := _keeper()
	k.reset(_chart(4, 1_000_000))
	var broken: Array = []
	k.combo_broken.connect(func(at: int) -> void: broken.append(at))
	_apply_seq(k, [PERFECT, PERFECT, PERFECT])
	k.apply(MISS)
	assert_eq(broken.size(), 1, "one break")
	assert_eq(broken[0], 3, "combo_broken reports the combo at the break")

func test_miss_at_zero_combo_does_not_break() -> void:
	var k := _keeper()
	k.reset(_chart(3, 1_000_000))
	var broken: Array = []
	k.combo_broken.connect(func(at: int) -> void: broken.append(at))
	k.apply(MISS) # combo already 0 — no spurious break
	assert_eq(broken.size(), 0)
	assert_eq(k.combo, 0)

func test_score_changed_signal_emitted() -> void:
	var k := _keeper()
	k.reset(_chart(4, 1_000_000))
	var scores: Array = []
	k.score_changed.connect(func(s: int) -> void: scores.append(s))
	_apply_seq(k, [PERFECT, PERFECT])
	assert_true(scores.size() >= 1, "score_changed fires as score grows")
	assert_eq(scores[scores.size() - 1], k.score, "signal carries current score")

# ---------------------------------------------------------------------------
# Accuracy: weighted mean of judgments over notes judged so far.
#   seq = P,GREAT,GOOD,MISS -> (1.0 + 0.8 + 0.5 + 0.0) / 4 = 0.575
# ---------------------------------------------------------------------------
func test_accuracy_is_weighted_mean() -> void:
	var k := _keeper()
	k.reset(_chart(4, 1_000_000))
	_apply_seq(k, [PERFECT, GREAT, GOOD, MISS])
	assert_almost_eq(k.accuracy, 0.575)
	assert_eq(k.counts["perfect"], 1)
	assert_eq(k.counts["great"], 1)
	assert_eq(k.counts["good"], 1)
	assert_eq(k.counts["miss"], 1)

func test_accuracy_starts_full_before_any_judgment() -> void:
	var k := _keeper()
	k.reset(_chart(4, 1_000_000))
	assert_almost_eq(k.accuracy, 1.0, 0.001, "no judgments -> nominal full accuracy")
	assert_eq(k.score, 0)

# ---------------------------------------------------------------------------
# Grades D..S keyed to final accuracy, comfortably inside each band.
# ---------------------------------------------------------------------------
func test_grade_thresholds() -> void:
	# S: all perfect -> 1.00
	var s := _keeper(); s.reset(_chart(5, 1_000_000))
	_apply_seq(s, [PERFECT, PERFECT, PERFECT, PERFECT, PERFECT])
	assert_eq(s.grade(), "S")
	# A: 3 perfect + 2 great -> (3 + 1.6)/5 = 0.92
	var a := _keeper(); a.reset(_chart(5, 1_000_000))
	_apply_seq(a, [PERFECT, PERFECT, PERFECT, GREAT, GREAT])
	assert_almost_eq(a.accuracy, 0.92)
	assert_eq(a.grade(), "A")
	# B: 3 perfect + 1 great + 1 good -> (3 + 0.8 + 0.5)/5 = 0.86
	var b := _keeper(); b.reset(_chart(5, 1_000_000))
	_apply_seq(b, [PERFECT, PERFECT, PERFECT, GREAT, GOOD])
	assert_almost_eq(b.accuracy, 0.86)
	assert_eq(b.grade(), "B")
	# C: 2 perfect + 1 great + 2 good -> (2 + 0.8 + 1.0)/5 = 0.76
	var c := _keeper(); c.reset(_chart(5, 1_000_000))
	_apply_seq(c, [PERFECT, PERFECT, GREAT, GOOD, GOOD])
	assert_almost_eq(c.accuracy, 0.76)
	assert_eq(c.grade(), "C")
	# D: all good -> 0.50
	var d := _keeper(); d.reset(_chart(5, 1_000_000))
	_apply_seq(d, [GOOD, GOOD, GOOD, GOOD, GOOD])
	assert_eq(d.grade(), "D")

# ---------------------------------------------------------------------------
# Full-combo and perfect-play flags (SPEC §4).
# ---------------------------------------------------------------------------
func test_full_combo_without_perfect() -> void:
	var k := _keeper()
	k.reset(_chart(3, 1_000_000))
	_apply_seq(k, [PERFECT, GREAT, GOOD]) # no miss, not all perfect
	assert_true(k.is_full_combo(), "no misses -> full combo")
	assert_false(k.is_perfect_play(), "a non-perfect judgment -> not perfect-play")

func test_perfect_play_requires_all_perfect() -> void:
	var k := _keeper()
	k.reset(_chart(3, 1_000_000))
	_apply_seq(k, [PERFECT, PERFECT, GREAT])
	assert_true(k.is_full_combo())
	assert_false(k.is_perfect_play())

func test_flags_false_before_any_note() -> void:
	var k := _keeper()
	k.reset(_chart(3, 1_000_000))
	assert_false(k.is_full_combo(), "nothing judged -> not a full combo")
	assert_false(k.is_perfect_play())

# ---------------------------------------------------------------------------
# reset() clears all state for a new attempt.
# ---------------------------------------------------------------------------
func test_reset_clears_previous_attempt() -> void:
	var k := _keeper()
	k.reset(_chart(4, 1_000_000))
	_apply_seq(k, [PERFECT, PERFECT, MISS, GREAT])
	assert_true(k.score > 0)
	k.reset(_chart(2, 500_000))
	assert_eq(k.score, 0)
	assert_eq(k.combo, 0)
	assert_eq(k.max_combo, 0)
	assert_almost_eq(k.accuracy, 1.0)
	assert_eq(k.counts["perfect"], 0)
	assert_eq(k.counts["miss"], 0)

# ---------------------------------------------------------------------------
# result() snapshot mirrors the score_submissions row (docs/DATA_MODEL.md).
# ---------------------------------------------------------------------------
func test_result_struct_shape_and_values() -> void:
	var k := _keeper()
	k.reset(_chart(4, 1_000_000))
	_apply_seq(k, [PERFECT, PERFECT, PERFECT, PERFECT])
	var r: Dictionary = k.result()
	assert_eq(r["score"], 1_000_000)
	assert_eq(r["max_score"], 1_000_000)
	assert_almost_eq(r["accuracy"], 1.0)
	assert_eq(r["max_combo"], 4)
	assert_eq(r["grade"], "S")
	assert_true(r["full_combo"])
	assert_true(r["perfect_play"])
	assert_eq(r["judgment_counts"]["perfect"], 4)

# ---------------------------------------------------------------------------
# Empty chart (max_score 0) never divides by zero and stays at 0.
# ---------------------------------------------------------------------------
func test_empty_chart_is_safe() -> void:
	var k := _keeper()
	k.reset(_chart(0, 0))
	assert_eq(k.score, 0)
	k.apply(PERFECT) # defensive: should not divide by zero
	assert_eq(k.score, 0)

# NONE is not a judged note and must change nothing.
func test_none_judgment_is_ignored() -> void:
	var k := _keeper()
	k.reset(_chart(4, 1_000_000))
	k.apply(PERFECT)
	var before: int = k.score
	k.apply(JudgmentWindows.Judgment.NONE)
	assert_eq(k.score, before, "NONE changes nothing")
	assert_eq(k.counts["perfect"], 1)
	assert_eq(k.combo, 1)
