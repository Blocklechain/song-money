# Judge (autoload singleton) — the input-judgment engine (SPEC §4, §5).
#
# Maps a lane tap at a given song time to the nearest eligible chart note and a
# JudgmentWindows.Judgment (Perfect / Great / Good), and expires unhit notes as
# MISS once song time passes note.t_ms + miss window.
#
# OWNED BY THE GODOT-GAMEPLAY (input-judgment) AGENT. The public API, signals and
# semantics below are the contract in ARCHITECTURE.md — do not change a
# signature/signal without updating that file.
#
# PURITY / TESTABILITY (SPEC §23): the hit->judgment mapping and the auto-miss
# expiry are pure functions of (chart notes, JudgmentWindows, the song time passed
# in). Judge never reads the frame clock and never reads the Conductor directly —
# the caller hands it `song_time_ms`, which is the Conductor's authoritative,
# offset- and calibration-compensated clock (SPEC §5). That keeps timing testable
# without a renderer or audio and keeps calibration applied in exactly one place.
#
# CALIBRATION-AWARE: because the `song_time_ms` the caller passes is already
# compensated by the Conductor (audio latency + chart offset + device
# calibration, SPEC §5), the `delta_ms` this engine computes is calibration-aware
# by construction. The acceptance/boundary thresholds themselves are the
# configurable `JudgmentWindows` resource handed to `setup()`.
#
# No `class_name` (collides with autoload global `Judge`). Access as `Judge`.
extends Node

# A note was judged for a hit. `judgment` is a JudgmentWindows.Judgment value.
signal note_judged(lane: int, judgment: int, delta_ms: float, note_index: int)
# A note expired unhit.
signal note_missed(lane: int, note_index: int)

# The active, configurable window set (Perfect/Great/Good/Miss ms). Public so UI
# and tests can read it; set via `setup()`.
var windows: JudgmentWindows

# --- internal judging state ------------------------------------------------
var _chart: Chart = null
# All notes of the active chart (shared, read-only; sorted ascending by t_ms).
var _notes: Array[ChartNote] = []
# Number of lanes for the active chart (0..lane_count-1). Defaults to 4.
var _lane_count: int = Chart.LANE_COUNT
# Per-lane list of note indices (into `_notes`), preserving the chart's ascending
# t_ms order, so a hit scans only its own lane.
var _lane_notes: Array = []
# Per-note flag: true once the note has been finalized (hit OR auto-missed) so it
# can never be judged twice.
var _finalized: Array[bool] = []
# Per-lane cursor: index into `_lane_notes[lane]` of the earliest note that has
# not yet been finalized. Pure optimization — never advances past an unfinalized
# note, so scans that start here never skip an eligible note.
var _cursor: Array[int] = []

# ============================================================================
# REQUIRED PUBLIC API — contract for build agents (ARCHITECTURE.md § Judge).
# ============================================================================

# Arms the judge for a chart with a given window set. Resets all per-note state.
# `judgment_windows` may be null — the documented defaults are used then.
func setup(chart: Chart, judgment_windows: JudgmentWindows) -> void:
	_chart = chart
	windows = judgment_windows if judgment_windows != null else JudgmentWindows.defaults()
	_notes = chart.notes if chart != null else ([] as Array[ChartNote])
	_lane_count = chart.lanes if (chart != null and chart.lanes > 0) else Chart.LANE_COUNT

	_lane_notes = []
	_cursor = []
	for _l in range(_lane_count):
		_lane_notes.append([] as Array[int])
		_cursor.append(0)

	_finalized = []
	_finalized.resize(_notes.size())
	for i in range(_notes.size()):
		_finalized[i] = false
		var lane := _notes[i].lane
		if lane >= 0 and lane < _lane_count:
			(_lane_notes[lane] as Array[int]).append(i)

# Registers a player tap on `lane` at `song_time_ms` (the Conductor's compensated
# clock). Consumes the nearest eligible, not-yet-finalized note in that lane whose
# absolute timing error is within the acceptance window (JudgmentWindows.hit_window_ms).
# Returns { "judgment": int, "note_index": int, "delta_ms": float } where
# delta_ms is signed (positive = the tap was LATE). When nothing is in range the
# result is { NONE, -1, 0.0 } and NO note is consumed / no signal emitted.
func judge_hit(lane: int, song_time_ms: float) -> Dictionary:
	var none_result := {"judgment": JudgmentWindows.Judgment.NONE, "note_index": -1, "delta_ms": 0.0}
	if windows == null:
		windows = JudgmentWindows.defaults()
	if lane < 0 or lane >= _lane_count:
		return none_result

	var accept := windows.hit_window_ms()
	var arr: Array[int] = _lane_notes[lane]

	var best_index := -1
	var best_err := INF
	var best_delta := 0.0
	for scan in range(_cursor[lane], arr.size()):
		var ni: int = arr[scan]
		if _finalized[ni]:
			continue
		var nt := float(_notes[ni].t_ms)
		# Notes are ascending in t_ms; once a note sits more than the acceptance
		# window in the future, every later note in the lane is too, so stop.
		if nt - song_time_ms > accept:
			break
		var delta := song_time_ms - nt
		var err := absf(delta)
		if err <= accept and err < best_err:
			best_err = err
			best_index = ni
			best_delta = delta

	if best_index == -1:
		return none_result

	var judgment: int = windows.judge(best_delta)
	# Within the acceptance window `judge()` never returns NONE, but guard anyway.
	if judgment == JudgmentWindows.Judgment.NONE:
		return none_result

	_finalized[best_index] = true
	_advance_cursor(lane)
	note_judged.emit(lane, judgment, best_delta, best_index)
	var bus := _bus()
	if bus != null:
		bus.note_judged.emit(lane, judgment, best_delta, best_index)
	return {"judgment": judgment, "note_index": best_index, "delta_ms": best_delta}

# Advances auto-miss expiry. Any not-yet-finalized note whose (t_ms + miss window)
# is strictly before `song_time_ms` is finalized and emitted as `note_missed`.
# Call once per frame from gameplay with the Conductor's clock.
func process_time(song_time_ms: float) -> void:
	if windows == null:
		return
	var miss := windows.miss_ms
	for lane in range(_lane_count):
		var arr: Array[int] = _lane_notes[lane]
		var c: int = _cursor[lane]
		while c < arr.size():
			var ni: int = arr[c]
			if _finalized[ni]:
				c += 1
				continue
			var nt := float(_notes[ni].t_ms)
			if song_time_ms > nt + miss:
				_finalized[ni] = true
				note_missed.emit(lane, ni)
				var bus := _bus()
				if bus != null:
					bus.note_missed.emit(lane, ni)
				c += 1
			else:
				# Ascending order: no later note in this lane can be expired yet.
				break
		_cursor[lane] = c

# ============================================================================
# internals
# ============================================================================

# Moves a lane cursor forward over any leading finalized notes so future scans
# start at the earliest still-active note.
func _advance_cursor(lane: int) -> void:
	var arr: Array[int] = _lane_notes[lane]
	var c: int = _cursor[lane]
	while c < arr.size() and _finalized[arr[c]]:
		c += 1
	_cursor[lane] = c

# Resolves the SignalBus autoload when running inside the tree; null in a
# standalone unit test (so judging is driveable without a SceneTree).
func _bus() -> Node:
	if not is_inside_tree():
		return null
	return get_node_or_null("/root/SignalBus")
