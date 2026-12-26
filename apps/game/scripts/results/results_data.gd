# ResultsData — the immutable, render-free snapshot of a finished attempt that
# the Results screen displays (SPEC §4 result screen). This is the mapping layer
# between ScoreKeeper's final state and the UI, kept as a pure data object so it
# is unit-testable headless, independently of any rendering (SPEC §23).
#
# It reads ONLY ScoreKeeper's documented public surface (score, max_combo,
# accuracy, counts, grade(), is_full_combo(), is_perfect_play()) plus the active
# Chart — it never recomputes scoring (that is ScoreKeeper's job, and the ranked
# score is recomputed server-side; SPEC §16). The personal-best fields are a
# LOCAL PLACEHOLDER for Phase 2; the real, server-authoritative personal best and
# leaderboard position arrive in Phase 3/4.
class_name ResultsData
extends RefCounted

# --- Identity / display metadata -------------------------------------------
var chart_id: String = ""
var song_id: String = ""
var song_title: String = ""
var song_artist: String = ""
var difficulty: String = Difficulty.EASY

# --- Performance (mirrors ScoreKeeper) -------------------------------------
var score: int = 0
var accuracy: float = 1.0           # 0..1
var grade: String = "D"
var max_combo: int = 0
var perfect_play: bool = false
var full_combo: bool = false
# Per-judgment tallies: keys "perfect"/"great"/"good"/"miss".
var counts: Dictionary = {"perfect": 0, "great": 0, "good": 0, "miss": 0}

# --- Personal-best SLOT (local placeholder; real PB is Phase 3/4) ----------
# previous_best == -1 means "no prior local best recorded for this chart+difficulty".
var previous_best: int = -1
var is_new_best: bool = false
# Signed delta vs the previous local best (0 when there is no prior best).
var pb_delta: int = 0

# ===========================================================================
# Pure mapping — the part covered by the headless test.
# `source` is any object exposing ScoreKeeper's public surface (the live
# ScoreKeeper autoload, or a fake in tests). `chart` may be null.
# `meta` optionally carries {"song_title", "song_artist"} (Phase 3 catalog fills
# these; Phase 2 falls back to the chart's ids).
# ===========================================================================
static func from_source(source: Object, chart: Chart, meta: Dictionary = {}, previous_best_score: int = -1) -> ResultsData:
	var d := ResultsData.new()

	if chart != null:
		d.chart_id = chart.chart_id
		d.song_id = chart.song_id
		d.difficulty = chart.difficulty

	d.song_title = String(meta.get("song_title", ""))
	d.song_artist = String(meta.get("song_artist", ""))
	if d.song_title.is_empty():
		d.song_title = d.song_id if not d.song_id.is_empty() else "Unknown Song"

	if source != null:
		d.score = int(source.score)
		d.accuracy = clampf(float(source.accuracy), 0.0, 1.0)
		d.max_combo = int(source.max_combo)
		d.grade = String(source.grade())
		d.full_combo = bool(source.is_full_combo())
		d.perfect_play = bool(source.is_perfect_play())
		d.counts = _normalize_counts(source.counts)

	d._apply_personal_best(previous_best_score)
	return d

# Captures the live final result from the ScoreKeeper autoload and the active
# Chart (Conductor.chart), consults the local PersonalBestStore for the prior
# best, records the new attempt, and returns the data object. Used by the
# Results screen when no result was explicitly injected. Defensive: tolerates a
# missing autoload so the scene never hard-crashes in isolation.
static func capture(meta: Dictionary = {}) -> ResultsData:
	var tree := Engine.get_main_loop() as SceneTree
	var sk: Object = null
	var chart: Chart = null
	if tree != null and tree.root != null:
		sk = tree.root.get_node_or_null("ScoreKeeper")
		var cond := tree.root.get_node_or_null("Conductor")
		if cond != null:
			chart = cond.chart

	var pb_store := PersonalBestStore.new()
	var key_id := chart.chart_id if chart != null else ""
	var key_diff := chart.difficulty if chart != null else Difficulty.EASY
	var prev := pb_store.best_for(key_id, key_diff)

	var data := from_source(sk, chart, meta, prev)

	# Record the attempt against the local placeholder store.
	if not key_id.is_empty():
		pb_store.record(key_id, key_diff, data.score)
	return data

# --- display helpers -------------------------------------------------------

func total_notes() -> int:
	return int(counts.get("perfect", 0)) + int(counts.get("great", 0)) \
		+ int(counts.get("good", 0)) + int(counts.get("miss", 0))

func accuracy_percent() -> float:
	return accuracy * 100.0

func accuracy_text() -> String:
	return "%.2f%%" % accuracy_percent()

func score_text() -> String:
	return group_thousands(score)

func previous_best_text() -> String:
	if previous_best < 0:
		return "—"
	return group_thousands(previous_best)

func pb_delta_text() -> String:
	if is_new_best and previous_best >= 0:
		return "+%s" % group_thousands(pb_delta)
	if previous_best < 0:
		return "First run"
	# Not a new best: show how far off the best we were.
	return "-%s" % group_thousands(absi(pb_delta))

func to_dict() -> Dictionary:
	return {
		"chart_id": chart_id,
		"song_id": song_id,
		"song_title": song_title,
		"song_artist": song_artist,
		"difficulty": difficulty,
		"score": score,
		"accuracy": accuracy,
		"grade": grade,
		"max_combo": max_combo,
		"perfect_play": perfect_play,
		"full_combo": full_combo,
		"counts": counts.duplicate(),
		"total_notes": total_notes(),
		"previous_best": previous_best,
		"is_new_best": is_new_best,
		"pb_delta": pb_delta,
	}

# --- internals -------------------------------------------------------------

func _apply_personal_best(prev: int) -> void:
	previous_best = prev
	if prev < 0:
		is_new_best = true   # first ever local run counts as a (new) best
		pb_delta = 0
	else:
		is_new_best = score > prev
		pb_delta = score - prev

static func _normalize_counts(raw: Variant) -> Dictionary:
	var out := {"perfect": 0, "great": 0, "good": 0, "miss": 0}
	if typeof(raw) == TYPE_DICTIONARY:
		for k in out.keys():
			out[k] = int((raw as Dictionary).get(k, 0))
	return out

# Thousands-grouped integer, e.g. 1234567 -> "1,234,567". Sign-preserving.
static func group_thousands(value: int) -> String:
	var neg := value < 0
	var digits := str(absi(value))
	var out := ""
	var count := 0
	for i in range(digits.length() - 1, -1, -1):
		out = digits[i] + out
		count += 1
		if count % 3 == 0 and i > 0:
			out = "," + out
	return ("-" + out) if neg else out
