# ScoreParityReplay — shared replay used by the cross-language parity harness
# (tests/parity_harness.gd) and the in-engine parity test (tests/score_parity_test.gd).
#
# Reduces a recorded tap stream to a normalized score result by driving the REAL
# gameplay engine (Judge + ScoreKeeper) exactly as a live play does — it does NOT
# reimplement scoring. Each tap is judged at its song-time via Judge.judge_hit and
# each unhit note auto-misses via Judge.process_time.
#
# CANONICAL FOLD ORDER (SPEC §16 parity correctness). ScoreKeeper's combo term is
# a sum of squares of run lengths, so the FINAL score depends on the order
# judgments are folded. The server recompute (scores/recompute.ts) folds its
# resolved notes in a fixed CANONICAL order: by resolution time, then note index
# (a hit resolves at its tap time, a miss at note.t_ms + miss_ms). To guarantee
# the authoritative server score always equals what the client computed — for
# EVERY chart, not just ones whose geometry happens to make arrival order match —
# this harness collects each emitted judgment WITH its (resolution_ms, note_index)
# and folds them into ScoreKeeper in that SAME canonical order, rather than in raw
# Judge-emission (arrival) order. The two implementations are now identical by
# construction (docs/LEADERBOARDS.md §3.2). PURE of any renderer/audio clock
# (SPEC §5, §23).
class_name ScoreParityReplay
extends RefCounted

const JudgeScript := preload("res://scripts/judgment/judge.gd")
const ScoreKeeperScript := preload("res://scripts/scoring/score_keeper.gd")

# Returns { score, accuracy, grade, max_combo, full_combo, perfect_play,
#           judgments:{perfect,great,good,miss} }.
static func score_stream(chart: Chart, raw_events: Array) -> Dictionary:
	var judge = JudgeScript.new()
	var keeper = ScoreKeeperScript.new()
	judge.setup(chart, null)       # documented default windows (25/55/95/140)
	keeper.reset(chart)

	var miss_ms := int(judge.windows.miss_ms)

	# Collect each judgment WITH its canonical sort key (resolution_ms, note_index):
	# a HIT resolves at its tap time (note.t_ms + signed delta), a MISS at
	# note.t_ms + miss_ms — identical to the server's ResolvedNote.resolution_ms.
	var resolved: Array = []
	judge.note_judged.connect(func(_lane, judgment, delta, ni):
		resolved.append({
			"res": int(round(float(chart.notes[ni].t_ms) + delta)),
			"ni": ni,
			"j": judgment,
		}))
	judge.note_missed.connect(func(_lane, ni):
		resolved.append({
			"res": chart.notes[ni].t_ms + miss_ms,
			"ni": ni,
			"j": JudgmentWindows.Judgment.MISS,
		}))

	var taps_at := {}
	var last_tap := 0
	for e in raw_events:
		var t := int(e["t_ms"])
		var lane := int(e["lane"])
		if not taps_at.has(t):
			taps_at[t] = []
		(taps_at[t] as Array).append(lane)
		last_tap = maxi(last_tap, t)

	var last_note := 0
	for n in chart.notes:
		last_note = maxi(last_note, n.t_ms)
	var end_t := maxi(last_note + miss_ms + 2, last_tap + 1)

	for t in range(0, end_t + 1):
		judge.process_time(float(t))
		if taps_at.has(t):
			for lane in taps_at[t]:
				judge.judge_hit(lane, float(t))

	# CANONICAL order: resolution time, then note index — byte-identical to the
	# server recompute's `resolved.sort(...)` (scores/recompute.ts).
	resolved.sort_custom(func(a, b):
		if a["res"] != b["res"]:
			return a["res"] < b["res"]
		return a["ni"] < b["ni"])

	for r in resolved:
		keeper.apply(r["j"])

	var r := keeper.result()
	var counts: Dictionary = r["judgment_counts"]
	return {
		"score": r["score"],
		"accuracy": r["accuracy"],
		"grade": r["grade"],
		"max_combo": r["max_combo"],
		"full_combo": r["full_combo"],
		"perfect_play": r["perfect_play"],
		"judgments": {
			"perfect": counts["perfect"],
			"great": counts["great"],
			"good": counts["good"],
			"miss": counts["miss"],
		},
	}
