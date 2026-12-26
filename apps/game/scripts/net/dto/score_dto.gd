# ScoreDTO — Godot mirror of the Phase-4 score-submission + recompute contracts
# (packages/contracts/src/dto/scores.ts, SPEC §16). snake_case, on-wire identical.
#
# The ranked score is the SERVER-RECOMPUTED score obtained by replaying the
# submitted input events against the PUBLISHED chart pinned to the session; the
# client-reported score is carried only for comparison and is NEVER trusted for
# ranking (SPEC §16). These are read-only views + request builders; redefine
# nothing. The canonical scoring model is docs/SCORING.md, implemented identically
# by the Godot ScoreKeeper and the server recompute.
class_name ScoreDTO
extends RefCounted

# Grade (mirror scores.ts Grade), S..D.
const GRADES := ["S", "A", "B", "C", "D"]

# Max taps accepted in one submission (payload bound / spam guard — SPEC §20).
const MAX_INPUT_EVENTS := 50000

# SubmissionOutcome.
const OUTCOME_ACCEPTED := "accepted"
const OUTCOME_FLAGGED := "flagged"

# SuspiciousReason (mirror scores.ts SuspiciousReason) — server-side flags; the
# client lists them only to honestly show why a result was withheld from ranking.
const REASON_INPUT_OUT_OF_BOUNDS := "input_out_of_bounds"
const REASON_SUPERHUMAN_TAP_RATE := "superhuman_tap_rate"
const REASON_INPUT_FLOOD := "input_flood"
const REASON_SCORE_MISMATCH := "score_mismatch"
const REASON_IMPOSSIBLE_ACCURACY := "impossible_accuracy"
const REASON_RATE_LIMITED := "rate_limited"


# One replayable tap (the contract's `InputEvent`): the tapped lane + the
# Conductor song-time (ms) at the tap, already offset-/calibration-compensated by
# the client clock (SPEC §5). Two integers per tap keeps a full song's log a few
# KB (SPEC §20). Named `TapEvent` here because Godot reserves the native class
# name `InputEvent`; the on-wire shape is unchanged ({lane, t_ms}).
class TapEvent:
	var lane: int = 0
	var t_ms: int = 0

	static func make(lane: int, t_ms: int) -> TapEvent:
		var e := TapEvent.new()
		e.lane = lane
		e.t_ms = t_ms
		return e

	static func from_dict(d: Dictionary) -> TapEvent:
		var e := TapEvent.new()
		e.lane = DtoUtil.i(d, "lane")
		e.t_ms = DtoUtil.i(d, "t_ms")
		return e

	func to_dict() -> Dictionary:
		return {"lane": lane, "t_ms": t_ms}


# Per-judgment tallies (mirror scores.ts JudgmentCounts).
class JudgmentCounts:
	var perfect: int = 0
	var great: int = 0
	var good: int = 0
	var miss: int = 0

	static func from_dict(d: Dictionary) -> JudgmentCounts:
		var c := JudgmentCounts.new()
		c.perfect = maxi(0, DtoUtil.i(d, "perfect"))
		c.great = maxi(0, DtoUtil.i(d, "great"))
		c.good = maxi(0, DtoUtil.i(d, "good"))
		c.miss = maxi(0, DtoUtil.i(d, "miss"))
		return c

	func to_dict() -> Dictionary:
		return {"perfect": perfect, "great": great, "good": good, "miss": miss}


# The client's own computed result (ClientReportedScore). Submitted for COMPARISON
# ONLY — a large divergence from the recompute raises a `score_mismatch` flag.
class ClientReportedScore:
	var score: int = 0
	var accuracy: float = 0.0
	var max_combo: int = 0
	var grade: String = "D"
	var full_combo: bool = false
	var perfect_play: bool = false
	var judgment_counts: JudgmentCounts = null

	# Build directly from a GameFlow.last_results / ScoreKeeper.result() summary —
	# the client mirror of the finished attempt (SPEC §4 keys).
	static func from_summary(summary: Dictionary) -> ClientReportedScore:
		var r := ClientReportedScore.new()
		r.score = maxi(0, DtoUtil.i(summary, "score"))
		r.accuracy = clampf(DtoUtil.f(summary, "accuracy"), 0.0, 1.0)
		r.max_combo = maxi(0, DtoUtil.i(summary, "max_combo"))
		r.grade = DtoUtil.s(summary, "grade", "D")
		r.full_combo = DtoUtil.b(summary, "full_combo")
		r.perfect_play = DtoUtil.b(summary, "perfect_play")
		# GameFlow summaries key the tallies under "counts"; ScoreKeeper.result()
		# under "judgment_counts". Accept either.
		var counts := DtoUtil.obj(summary, "judgment_counts")
		if counts.is_empty():
			counts = DtoUtil.obj(summary, "counts")
		r.judgment_counts = JudgmentCounts.from_dict(counts)
		return r

	func to_dict() -> Dictionary:
		var d := {
			"score": score,
			"accuracy": accuracy,
			"max_combo": max_combo,
			"grade": grade,
			"full_combo": full_combo,
			"perfect_play": perfect_play,
		}
		if judgment_counts != null:
			d["judgment_counts"] = judgment_counts.to_dict()
		return d


# POST /scores request body (ScoreSubmission): the session id, the ordered tap
# log, and the client-reported result (comparison only).
class Submission:
	var session_id: String = ""
	var input_events: Array = []          # Array[InputEvent]
	var client_reported: ClientReportedScore = null

	func to_dict() -> Dictionary:
		var events: Array = []
		for e in input_events:
			events.append(e.to_dict())
		return {
			"session_id": session_id,
			"input_events": events,
			"client_reported": client_reported.to_dict() if client_reported != null else {},
		}


# The AUTHORITATIVE server recompute output (ScoreRecomputeResult). Present for
# parity; the SubmissionResult below is what POST /scores actually returns.
class RecomputeResult:
	var score: int = 0
	var accuracy: float = 0.0
	var combo: int = 0
	var max_combo: int = 0
	var grade: String = "D"
	var judgments: JudgmentCounts = null
	var suspicious_reasons: Array = []     # Array[String]

	static func from_dict(d: Dictionary) -> RecomputeResult:
		var r := RecomputeResult.new()
		r.score = maxi(0, DtoUtil.i(d, "score"))
		r.accuracy = clampf(DtoUtil.f(d, "accuracy"), 0.0, 1.0)
		r.combo = maxi(0, DtoUtil.i(d, "combo"))
		r.max_combo = maxi(0, DtoUtil.i(d, "max_combo"))
		r.grade = DtoUtil.s(d, "grade", "D")
		r.judgments = JudgmentCounts.from_dict(DtoUtil.obj(d, "judgments"))
		r.suspicious_reasons.clear()
		for v in DtoUtil.arr(d, "suspicious_reasons"):
			r.suspicious_reasons.append(str(v))
		return r


# POST /scores response (SubmissionResult): the authoritative recomputed result +
# its ranking disposition. `outcome` is accepted (visible) or flagged (recorded,
# hidden pending review). `rank` is the 1-based board position for an accepted
# personal best, else null.
class SubmissionResult:
	var submission_id: String = ""
	var session_id: String = ""
	var outcome: String = ScoreDTO.OUTCOME_ACCEPTED
	var score: int = 0
	var accuracy: float = 0.0
	var grade: String = "D"
	var max_combo: int = 0
	var full_combo: bool = false
	var perfect_play: bool = false
	var judgment_counts: JudgmentCounts = null
	var has_rank: bool = false
	var rank: int = 0
	var personal_best: bool = false
	var suspicious_reasons: Array = []     # Array[String]
	var created_at: String = ""

	static func from_dict(d: Dictionary) -> SubmissionResult:
		var r := SubmissionResult.new()
		r.submission_id = DtoUtil.s(d, "submission_id")
		r.session_id = DtoUtil.s(d, "session_id")
		r.outcome = DtoUtil.s(d, "outcome", ScoreDTO.OUTCOME_ACCEPTED)
		r.score = maxi(0, DtoUtil.i(d, "score"))
		r.accuracy = clampf(DtoUtil.f(d, "accuracy"), 0.0, 1.0)
		r.grade = DtoUtil.s(d, "grade", "D")
		r.max_combo = maxi(0, DtoUtil.i(d, "max_combo"))
		r.full_combo = DtoUtil.b(d, "full_combo")
		r.perfect_play = DtoUtil.b(d, "perfect_play")
		r.judgment_counts = JudgmentCounts.from_dict(DtoUtil.obj(d, "judgment_counts"))
		r.has_rank = DtoUtil.has_value(d, "rank")
		r.rank = maxi(0, DtoUtil.i(d, "rank"))
		r.personal_best = DtoUtil.b(d, "personal_best")
		r.suspicious_reasons.clear()
		for v in DtoUtil.arr(d, "suspicious_reasons"):
			r.suspicious_reasons.append(str(v))
		r.created_at = DtoUtil.s(d, "created_at")
		return r

	func is_accepted() -> bool:
		return outcome == ScoreDTO.OUTCOME_ACCEPTED

	func is_flagged() -> bool:
		return outcome == ScoreDTO.OUTCOME_FLAGGED


# GET /scores/:id/share (ShareableResult): the public, read-only card behind a
# shareable result URL (SPEC §21). Only accepted submissions are shareable.
class ShareableResult:
	var submission_id: String = ""
	var song_id: String = ""
	var song_title: String = ""
	var artist_name: String = ""
	var difficulty: String = Difficulty.EASY
	var chart_version: int = 1
	var user_handle: String = ""
	var score: int = 0
	var accuracy: float = 0.0
	var grade: String = "D"
	var max_combo: int = 0
	var full_combo: bool = false
	var perfect_play: bool = false
	var has_rank: bool = false
	var rank: int = 0
	var achieved_at: String = ""
	var share_path: String = ""

	static func from_dict(d: Dictionary) -> ShareableResult:
		var r := ShareableResult.new()
		r.submission_id = DtoUtil.s(d, "submission_id")
		r.song_id = DtoUtil.s(d, "song_id")
		r.song_title = DtoUtil.s(d, "song_title")
		r.artist_name = DtoUtil.s(d, "artist_name")
		r.difficulty = DtoUtil.s(d, "difficulty", Difficulty.EASY)
		r.chart_version = maxi(1, DtoUtil.i(d, "chart_version", 1))
		r.user_handle = DtoUtil.s(d, "user_handle")
		r.score = maxi(0, DtoUtil.i(d, "score"))
		r.accuracy = clampf(DtoUtil.f(d, "accuracy"), 0.0, 1.0)
		r.grade = DtoUtil.s(d, "grade", "D")
		r.max_combo = maxi(0, DtoUtil.i(d, "max_combo"))
		r.full_combo = DtoUtil.b(d, "full_combo")
		r.perfect_play = DtoUtil.b(d, "perfect_play")
		r.has_rank = DtoUtil.has_value(d, "rank")
		r.rank = maxi(0, DtoUtil.i(d, "rank"))
		r.achieved_at = DtoUtil.s(d, "achieved_at")
		r.share_path = DtoUtil.s(d, "share_path")
		return r
