# SessionService — typed, UI-facing facade over the Phase-4 ranked-session API
# (SPEC §16). Opens a ranked session before a play and submits the recorded
# result after it, parsing the ApiClient envelopes into SessionDTO / ScoreDTO
# mirrors. Mirrors the Phase-3 Catalog/Economy facade style, but is NOT an
# autoload (project.godot is owned by the lead) — a ranked-play flow / screen
# instances it: `var sessions := SessionService.new()`.
#
# Server-authoritative (SPEC §16): this facade never decides a ranked outcome. It
# relays the open/submit calls and surfaces whatever the server returns (including
# a `flagged` disposition). In OFFLINE/FIXTURE mode the underlying ApiClient
# REFUSES ranked writes, so `open`/`submit` return null with a labelled error —
# never a fabricated session or score.
class_name SessionService
extends RefCounted

var _last_error: String = ""
var _last_code: String = ""

func last_error() -> String:
	return _last_error

func last_code() -> String:
	return _last_code

func _note(res: ApiResult) -> void:
	if res == null:
		_last_error = "no response"
		_last_code = "internal"
	elif res.ok:
		_last_error = ""
		_last_code = ""
	else:
		_last_error = res.message
		_last_code = res.code

# Open a ranked session bound to (song, difficulty, chart_version). Returns the
# pinned RankedSession, or null on failure (read last_error/last_code). The caller
# should verify `session.matches_chart(chart)` before trusting the board.
func open(song_id: String, difficulty: String, chart_version: int) -> SessionDTO.RankedSession:
	var res: ApiResult = await Api.open_ranked_session(song_id, difficulty, chart_version)
	_note(res)
	if res == null or not res.ok:
		return null
	return SessionDTO.RankedSession.from_dict(res.data)

# Read one of the caller's sessions (diagnostics / resume).
func fetch(session_id: String) -> SessionDTO.RankedSession:
	var res: ApiResult = await Api.get_ranked_session(session_id)
	_note(res)
	if res == null or not res.ok:
		return null
	return SessionDTO.RankedSession.from_dict(res.data)

# Submit a built ScoreDTO.Submission; returns the AUTHORITATIVE SubmissionResult.
func submit(submission: ScoreDTO.Submission) -> ScoreDTO.SubmissionResult:
	if submission == null:
		_last_error = "no submission (ranked session not bound)"
		_last_code = "unprocessable"
		return null
	var res: ApiResult = await Api.submit_score(
		submission.session_id,
		_event_dicts(submission),
		submission.client_reported.to_dict() if submission.client_reported != null else {})
	_note(res)
	if res == null or not res.ok:
		return null
	return ScoreDTO.SubmissionResult.from_dict(res.data)

# Convenience: build the submission from a recorder + the finished-attempt summary
# (GameFlow.last_results) and submit it in one call. Returns null when the
# recorder has no bound session or the submit fails.
func submit_recording(recorder: SessionRecorder, client_reported_summary: Dictionary) -> ScoreDTO.SubmissionResult:
	if recorder == null:
		_last_error = "no recorder"
		_last_code = "internal"
		return null
	var submission := recorder.build_submission(client_reported_summary)
	if submission == null:
		_last_error = "recording has no bound ranked session"
		_last_code = "unprocessable"
		return null
	return await submit(submission)

func _event_dicts(submission: ScoreDTO.Submission) -> Array:
	var out: Array = []
	for e in submission.input_events:
		out.append(e.to_dict())
	return out
