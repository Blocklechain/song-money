# ScoreKeeper (autoload singleton) — deterministic scoring + combo + accuracy
# (SPEC §4, docs/SCORING.md).
#
# No `class_name` (collides with the autoload global `ScoreKeeper`). Access it
# as `ScoreKeeper`.
#
# ============================================================================
# SCORING MODEL (Phase 2 — finalized by the scoring agent).
# ----------------------------------------------------------------------------
# The ranked score is recomputed server-side from the submitted gameplay events
# (SPEC §16); this is the LOCAL / presentational mirror and must be
# DETERMINISTIC given the judged events and NORMALIZED against `chart.max_score`
# so two players on the same `chart_id` compare meaningfully (SPEC §4, §16).
#
# `chart.max_score` is a fixed normalized ceiling (1_000_000 for any non-empty
# chart — see services/chart-worker .../generate/scoring.py::compute_max_score).
# A perfect, full-combo performance earns EXACTLY `max_score`; everything else
# is a proper fraction of it. The model therefore never depends on note count,
# so it cannot silently diverge from the server denominator.
#
# Let N = chart.note_count (total notes) and, over the events applied so far:
#   acc_sum   = Σ judgment_weight(j)                 (PERFECT 1.0, GREAT 0.8,
#                                                      GOOD 0.5, MISS 0.0)
#   sum_sq    = Σ (length of each maximal unbroken combo run)²
#             = _sum_sq_completed + combo²           (the live run is combo²)
#
#   acc_component   = acc_sum / N                    (→ 1.0 iff every note PERFECT)
#   combo_component = sum_sq / N²                    (→ 1.0 iff one unbroken run
#                                                      of length N — a full combo)
#   score = round( max_score * (ACC_WEIGHT·acc_component
#                               + COMBO_WEIGHT·combo_component) )
#
# ACC_WEIGHT + COMBO_WEIGHT = 1.0, so a flawless play yields max_score exactly.
# The combo term is a sum-of-squares of run lengths: a single break costs more
# than its one missed note because it also shortens (squares) the broken run —
# this is what rewards consistency / full combos (SPEC §4) while staying bounded
# in [0, max_score]. The score accumulates monotonically as hits land because
# the denominators are the whole-song totals (N, N²), not the notes seen so far.
#
# DISPLAYED accuracy is acc_sum over the notes JUDGED so far (0..1), which equals
# acc_component only once every note has been judged. Grades are keyed to final
# accuracy; perfect-play is the distinct all-PERFECT designation (SPEC §4).
#
# All math is a pure fold over integer / float inputs with no reference to
# frame time or a renderer, so it is unit-testable headless (SPEC §5, §23).
# ============================================================================
extends Node

signal score_changed(score: int)
signal combo_changed(combo: int)
signal combo_broken(at_combo: int)

# --- Model constants --------------------------------------------------------
const ACC_WEIGHT := 0.9
const COMBO_WEIGHT := 0.1

# Per-judgment quality weight feeding accuracy + the accuracy score component.
const WEIGHT_PERFECT := 1.0
const WEIGHT_GREAT := 0.8
const WEIGHT_GOOD := 0.5
const WEIGHT_MISS := 0.0

# Grade thresholds on FINAL accuracy (0..1), descending (SPEC §4: D→S).
# A flawless (all-PERFECT) play is additionally flagged perfect-play.
const GRADE_S := 0.95
const GRADE_A := 0.90
const GRADE_B := 0.80
const GRADE_C := 0.70
# below GRADE_C → "D".

# --- Public state (read-only to consumers) ---------------------------------
var score: int = 0
var combo: int = 0
var max_combo: int = 0
var accuracy: float = 1.0
# Per-judgment tallies: keys "perfect"/"great"/"good"/"miss".
var counts: Dictionary = {"perfect": 0, "great": 0, "good": 0, "miss": 0}

# --- Private accumulators ---------------------------------------------------
var _max_score: int = 0        # normalization denominator (chart.max_score)
var _note_count: int = 0       # N — total notes in the chart
var _judged: int = 0           # notes judged so far (k)
var _acc_sum: float = 0.0      # Σ judgment weights
var _sum_sq_completed: int = 0 # Σ (length²) of combo runs already broken
var _bus: Node = null          # /root/SignalBus when running as the autoload

func _ready() -> void:
	# When live as the autoload, mirror our signals onto the SignalBus hub so UI
	# / visualizers can subscribe there (ARCHITECTURE.md). A throwaway instance
	# in a headless test is never added to the tree, so `_ready` does not run and
	# `_bus` stays null — the scoring logic has no SignalBus dependency (SPEC §23).
	_bus = get_node_or_null(^"/root/SignalBus")

# ============================================================================
# REQUIRED PUBLIC API — contract for build agents (ARCHITECTURE.md § ScoreKeeper).
# ============================================================================

# Zero all counters for a new attempt at `chart`; store chart.max_score as the
# normalization denominator and chart.note_count as N.
func reset(chart: Chart) -> void:
	score = 0
	combo = 0
	max_combo = 0
	accuracy = 1.0
	counts = {"perfect": 0, "great": 0, "good": 0, "miss": 0}
	_judged = 0
	_acc_sum = 0.0
	_sum_sq_completed = 0
	if chart != null:
		_max_score = chart.max_score
		_note_count = chart.note_count
	else:
		_max_score = 0
		_note_count = 0

# Fold one judged event (a JudgmentWindows.Judgment value) into score / combo /
# accuracy / tallies and emit the relevant signals. NONE is not a judged note
# and is ignored. Deterministic given the sequence of judgments.
func apply(judgment: int) -> void:
	match judgment:
		JudgmentWindows.Judgment.PERFECT:
			_acc_sum += WEIGHT_PERFECT
			counts["perfect"] += 1
			_judged += 1
			_advance_combo()
		JudgmentWindows.Judgment.GREAT:
			_acc_sum += WEIGHT_GREAT
			counts["great"] += 1
			_judged += 1
			_advance_combo()
		JudgmentWindows.Judgment.GOOD:
			_acc_sum += WEIGHT_GOOD
			counts["good"] += 1
			_judged += 1
			_advance_combo()
		JudgmentWindows.Judgment.MISS:
			_acc_sum += WEIGHT_MISS
			counts["miss"] += 1
			_judged += 1
			_break_combo()
		_:
			# NONE / unknown: not a judged note; change nothing.
			return

	_update_accuracy()
	_update_score()

# Letter grade D..S for the current accuracy (SPEC §4). Mid-play it reflects the
# running accuracy; at the results screen it is the final grade.
func grade() -> String:
	if accuracy >= GRADE_S:
		return "S"
	if accuracy >= GRADE_A:
		return "A"
	if accuracy >= GRADE_B:
		return "B"
	if accuracy >= GRADE_C:
		return "C"
	return "D"

# True when at least one note was judged and none was a miss (SPEC §4).
func is_full_combo() -> bool:
	return _judged > 0 and counts["miss"] == 0

# True when at least one note was judged and every one was a Perfect — the
# distinct perfect-play designation (SPEC §4).
func is_perfect_play() -> bool:
	return _judged > 0 and counts["perfect"] == _judged

# Immutable snapshot for the results screen / score submission. Keys mirror the
# `score_submissions` row (docs/DATA_MODEL.md) so the net layer can submit it
# directly; `score`/`accuracy`/`grade` here are the local mirror (the ranked
# values are recomputed server-side, SPEC §16).
func result() -> Dictionary:
	return {
		"score": score,
		"max_score": _max_score,
		"accuracy": accuracy,
		"max_combo": max_combo,
		"grade": grade(),
		"full_combo": is_full_combo(),
		"perfect_play": is_perfect_play(),
		"judgment_counts": counts.duplicate(),
	}

# ============================================================================
# Internals
# ============================================================================

func _advance_combo() -> void:
	combo += 1
	if combo > max_combo:
		max_combo = combo
	combo_changed.emit(combo)
	if _bus != null:
		_bus.combo_changed.emit(combo)

func _break_combo() -> void:
	if combo > 0:
		_sum_sq_completed += combo * combo
		var at := combo
		combo = 0
		combo_broken.emit(at)
		combo_changed.emit(0)
		if _bus != null:
			_bus.combo_broken.emit(at)
			_bus.combo_changed.emit(0)

func _update_accuracy() -> void:
	if _judged > 0:
		accuracy = _acc_sum / float(_judged)
	else:
		accuracy = 1.0

func _update_score() -> void:
	var next := _compute_score()
	if next != score:
		score = next
		score_changed.emit(score)
		if _bus != null:
			_bus.score_changed.emit(score)

# Pure: the normalized score for the current accumulators. See the model header.
func _compute_score() -> int:
	if _note_count <= 0 or _max_score <= 0:
		return 0
	var acc_component := _acc_sum / float(_note_count)
	var sum_sq := float(_sum_sq_completed + combo * combo)
	var combo_component := sum_sq / float(_note_count * _note_count)
	var fraction := ACC_WEIGHT * acc_component + COMBO_WEIGHT * combo_component
	return int(round(float(_max_score) * fraction))
