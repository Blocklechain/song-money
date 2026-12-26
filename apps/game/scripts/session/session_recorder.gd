# SessionRecorder — the Phase-4 ranked INPUT-RECORDING seam (SPEC §16).
#
# Competitive integrity is server-authoritative: the leaderboard score is the
# server's recompute of the submitted input events against the pinned published
# chart; the client score is never trusted for ranking (SPEC §16). This recorder
# is the client half — it captures the ordered tap log ({lane, t_ms}) a play
# produces so it can be submitted on completion.
#
# DESIGN (additive, observation-only — SPEC §16 "keep gameplay responsive"):
#   * It RECORDS; it never judges, scores, or gates input. The Phase-2 play path
#     (LaneInput → Judge.judge_hit → ScoreKeeper) is completely unchanged.
#   * `t_ms` is the Conductor song-time at the tap (already offset-/calibration-
#     compensated, SPEC §5) — the exact value handed to Judge.judge_hit, so the
#     server replays against the identical timeline the player saw.
#   * It is OWNED BY the GameFlow autoload, which arms a fresh recording when an
#     attempt's count-in begins and clears it when the loop goes idle (GameFlow
#     self-wires this from its own play_state signal — no Phase-2 method bodies
#     change). The gameplay scene feeds taps via `GameFlow.record_tap(lane, t_ms)`
#     (one additive, observation-only line in scenes/game/game.gd).
#   * NO per-note network: a ranked session is opened once at play start and the
#     whole event log is submitted once at completion (SPEC §16/§20).
#
# This has a `class_name` (it is instanced by GameFlow, not an autoload).
class_name SessionRecorder
extends RefCounted

# Hard cap on retained taps (mirror ScoreDTO.MAX_INPUT_EVENTS / contract
# MAX_INPUT_EVENTS). Beyond it we stop appending and set `overflowed` — a human
# cannot tap 50k times in a song, so the server would flag `input_flood` anyway;
# we just never grow an unbounded buffer on-device (SPEC §20).
const MAX_EVENTS := ScoreDTO.MAX_INPUT_EVENTS

var _recording: bool = false
var _overflowed: bool = false
# The chart/session this recording is bound to (song_id, difficulty, chart_version,
# chart_id, content_hash, note_count, max_score, session_id). session_id is filled
# once a RankedSession is opened + bound; empty for an unranked/casual capture.
var _binding: Dictionary = {}
var _events: Array[ScoreDTO.TapEvent] = []

# ---------------------------------------------------------------------------
# Lifecycle
# ---------------------------------------------------------------------------

# Arm a fresh recording for a new attempt. `binding` describes the chart being
# played (see field list above). Clears any prior buffer — a restart re-arms.
func begin(binding: Dictionary = {}) -> void:
	_binding = binding.duplicate(true)
	_events.clear()
	_overflowed = false
	_recording = true

# Attach the server-opened ranked session once it exists (sets session_id and the
# authoritative chart identity the server pinned). Safe to call after `begin`.
func bind_session(session: SessionDTO.RankedSession) -> void:
	if session == null:
		return
	_binding["session_id"] = session.session_id
	_binding["chart_id"] = session.chart_id
	_binding["content_hash"] = session.chart_content_hash
	_binding["note_count"] = session.note_count
	_binding["max_score"] = session.max_score
	_binding["chart_version"] = session.chart_version

# Stop recording but KEEP the buffer so it can be submitted (called on song
# completion). `clear` fully discards it (called when the loop goes idle / quits).
func finish() -> void:
	_recording = false

func clear() -> void:
	_recording = false
	_overflowed = false
	_binding = {}
	_events.clear()

# ---------------------------------------------------------------------------
# Recording (hot path — kept trivial; SPEC §16 "responsive")
# ---------------------------------------------------------------------------

# Record one tap. No-op unless recording. `t_ms` is rounded to an int (the
# contract InputEvent.t_ms is an integer). Observation-only.
func record(lane: int, t_ms: float) -> void:
	if not _recording:
		return
	if _events.size() >= MAX_EVENTS:
		_overflowed = true
		return
	_events.append(ScoreDTO.TapEvent.make(lane, int(round(t_ms))))

# ---------------------------------------------------------------------------
# Reads
# ---------------------------------------------------------------------------

func is_recording() -> bool:
	return _recording

func overflowed() -> bool:
	return _overflowed

func event_count() -> int:
	return _events.size()

func binding() -> Dictionary:
	return _binding.duplicate(true)

func session_id() -> String:
	return str(_binding.get("session_id", ""))

func has_session() -> bool:
	return session_id() != ""

# The recorded taps as InputEvent objects (a shallow copy of the buffer array).
func events() -> Array:
	return _events.duplicate()

# The recorded taps as wire dicts ({lane, t_ms}) for a ScoreSubmission body.
func events_as_dicts() -> Array:
	var out: Array = []
	for e in _events:
		out.append(e.to_dict())
	return out

# Assemble a ScoreDTO.Submission from the recording + a client-reported result
# dict (e.g. GameFlow.last_results / ScoreKeeper.result()). Returns null when no
# session is bound (an unranked capture cannot be submitted).
func build_submission(client_reported_summary: Dictionary) -> ScoreDTO.Submission:
	if not has_session():
		return null
	var sub := ScoreDTO.Submission.new()
	sub.session_id = session_id()
	sub.input_events = _events.duplicate()
	sub.client_reported = ScoreDTO.ClientReportedScore.from_summary(client_reported_summary)
	return sub
