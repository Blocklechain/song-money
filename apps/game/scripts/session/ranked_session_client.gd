# RankedSessionClient — the game-side RANKED-PLAY COORDINATOR (SPEC §16, Phase 4).
#
# This is the "ranked flow" the game ARCHITECTURE describes: it opens a ranked
# session at play start, binds it to the GameFlow-owned input recorder, and on
# song completion submits the recorded tap log, surfacing the AUTHORITATIVE
# server result (server-recomputed score + rank + accepted/flagged) to the
# results screen. It owns none of the gameplay/judgment path — it only
# orchestrates the three network touchpoints a ranked attempt has (open once,
# submit once, optional retry), so normal play stays fully responsive and offline
# (SPEC §16/§20: no per-note network).
#
# COMPETITIVE INTEGRITY (SPEC §16). The leaderboard score is the server's
# recompute of the submitted events against the pinned published chart; the
# client score is NEVER trusted for ranking. This coordinator therefore:
#   * opens an authenticated session bound to (user, song, difficulty,
#     chart_version); a stale chart_version is rejected server-side (409);
#   * asserts the chart it actually played matches the one the server pinned
#     (content hash + note count) before trusting the attempt as ranked — a
#     mismatch degrades the attempt to UNRANKED rather than submitting bytes the
#     player did not play;
#   * submits the client's own result for COMPARISON ONLY and applies whatever
#     disposition the server returns (accepted → ranked; flagged → recorded but
#     hidden pending moderation). It never decides the outcome itself.
#
# GRACEFUL DEGRADATION (SPEC §16 "keep gameplay responsive"; §20 "ranked
# submission may need a connection"). Ranked is strictly additive to the Phase-2
# loop:
#   * If a session cannot be opened (offline, not signed in, 409 stale version,
#     chart mismatch) the attempt silently proceeds UNRANKED — the player still
#     plays and still sees their local result.
#   * If the one submit fails (offline / timeout), the local result is still
#     shown and the submission is PERSISTED to a durable SubmissionQueue to be
#     retried later (on reconnect / next launch). The player never loses a ranked
#     attempt to a transient network error.
#
# USAGE (a ranked-play screen / the GameFlow ranked wiring drives it; this is a
# plain `class_name`, not an autoload — project.godot is owned by the lead):
#   var ranked := RankedSessionClient.new()
#   # at play start (after GameFlow armed the recording on COUNTDOWN):
#   await ranked.start(song_id, difficulty, chart_version, chart, GameFlow.recorder)
#   # on GameFlow.song_complete:
#   var result := await ranked.complete(GameFlow.recorder, GameFlow.last_results)
#   # results screen reads ranked.disposition() / ranked.last_result().
#   # on reconnect / next launch, drain any deferred attempts:
#   await ranked.flush_pending()
class_name RankedSessionClient
extends RefCounted

# Disposition of the current attempt — what the results screen renders.
const DISPOSITION_IDLE := "idle"            # nothing attempted yet
const DISPOSITION_UNRANKED := "unranked"    # casual play (no session opened/bound)
const DISPOSITION_RANKED := "ranked"        # session open; awaiting completion
const DISPOSITION_ACCEPTED := "accepted"    # server accepted + ranked the score
const DISPOSITION_FLAGGED := "flagged"      # recorded but hidden pending review
const DISPOSITION_DEFERRED := "deferred"    # submit failed; queued for retry

# Emitted when a ranked session is successfully opened + bound (the attempt is
# ranked). `session` is the pinned SessionDTO.RankedSession.
signal ranked_started(session)
# Emitted when ranked could not start — the attempt proceeds UNRANKED. `code` is
# the machine reason (e.g. unauthorized / unprocessable / conflict / chart_mismatch).
signal ranked_unavailable(code, message)
# Emitted when the authoritative SubmissionResult is applied (accepted OR flagged).
signal result_received(result)
# Emitted when a submit could not reach the server and was queued for retry.
signal submission_deferred(session_id)

var _sessions: SessionService
var _queue: SubmissionQueue

var _session: SessionDTO.RankedSession = null
var _disposition: String = DISPOSITION_IDLE
var _last_result: ScoreDTO.SubmissionResult = null
var _last_error: String = ""
var _last_code: String = ""

# Dependencies are injectable (a headless test supplies fakes / a throwaway queue
# path); defaults wire the real SessionService + the durable default queue.
func _init(sessions: SessionService = null, queue: SubmissionQueue = null) -> void:
	_sessions = sessions if sessions != null else SessionService.new()
	_queue = queue if queue != null else SubmissionQueue.new()

# ---------------------------------------------------------------------------
# Play start — open + bind the ranked session
# ---------------------------------------------------------------------------

# Open a ranked session for this attempt and bind it to `recorder` (the
# GameFlow-owned recorder, already armed for this attempt on COUNTDOWN). Returns
# the pinned RankedSession on success, or null when the attempt proceeds UNRANKED
# (never throws — ranked is additive to the play loop). `chart` is the chart the
# client actually loaded/played; it is asserted against the server-pinned chart.
#
# ORDERING. GameFlow arms the recording (`recorder.begin`) on COUNTDOWN, which
# replaces the binding; this call's `recorder.bind_session` runs AFTER the open
# resolves, so it layers the server session id onto the armed recording without
# being clobbered. Call it at/after play start, not before COUNTDOWN.
func start(song_id: String, difficulty: String, chart_version: int, chart: Chart, recorder: SessionRecorder) -> SessionDTO.RankedSession:
	_reset_attempt()

	var session: SessionDTO.RankedSession = await _sessions.open(song_id, difficulty, chart_version)
	_last_error = _sessions.last_error()
	_last_code = _sessions.last_code()

	if session == null:
		# Offline / not signed in / stale version — play on, unranked.
		_disposition = DISPOSITION_UNRANKED
		ranked_unavailable.emit(_last_code, _last_error)
		return null

	if not session.is_open():
		_disposition = DISPOSITION_UNRANKED
		_last_code = "conflict"
		_last_error = "server returned a non-open session"
		ranked_unavailable.emit(_last_code, _last_error)
		return null

	# Competitive-integrity guard (SPEC §16): refuse to treat the attempt as ranked
	# unless the chart the player actually played matches the one the server pinned
	# to the session (content hash + note count). A stale/divergent cached chart
	# would otherwise be scored against bytes the player did not see.
	if chart != null and not session.matches_chart(chart):
		_disposition = DISPOSITION_UNRANKED
		_last_code = "chart_mismatch"
		_last_error = "played chart does not match the server-pinned chart (refresh the catalog)"
		ranked_unavailable.emit(_last_code, _last_error)
		return null

	if recorder != null:
		recorder.bind_session(session)
	_session = session
	_disposition = DISPOSITION_RANKED
	ranked_started.emit(session)
	return session

# ---------------------------------------------------------------------------
# Song completion — submit the recorded result
# ---------------------------------------------------------------------------

# Submit the recorded tap log for the finished attempt and return the
# AUTHORITATIVE SubmissionResult, or null when there is nothing to submit
# (unranked attempt) or the submit was deferred (offline/failed → queued).
# `client_summary` is GameFlow.last_results / ScoreKeeper.result() — carried for
# server-side comparison only (SPEC §16), never trusted for ranking.
func complete(recorder: SessionRecorder, client_summary: Dictionary) -> ScoreDTO.SubmissionResult:
	if recorder == null:
		_disposition = DISPOSITION_UNRANKED
		return null
	var submission := recorder.build_submission(client_summary)
	if submission == null:
		# No bound ranked session — a casual attempt. The local result is shown by
		# the normal results flow; there is nothing to rank.
		_disposition = DISPOSITION_UNRANKED
		return null

	# WRITE-BEFORE-SEND (SPEC §16/§20): persist the submission BEFORE the network
	# attempt so a crash / kill mid-submit never loses the ranked attempt.
	_queue.enqueue(submission)

	var result: ScoreDTO.SubmissionResult = await _sessions.submit(submission)
	_last_error = _sessions.last_error()
	_last_code = _sessions.last_code()
	return _settle(submission.session_id, result)

# Apply (or defer) a submission result. A non-null result is authoritative: it is
# recorded, dropped from the retry queue, and surfaced. A null result (submit
# failed) is left queued for retry and reported as deferred.
func _settle(session_id: String, result: ScoreDTO.SubmissionResult) -> ScoreDTO.SubmissionResult:
	if result == null:
		_disposition = DISPOSITION_DEFERRED
		submission_deferred.emit(session_id)
		return null
	_queue.remove(session_id)
	_last_result = result
	_disposition = DISPOSITION_FLAGGED if result.is_flagged() else DISPOSITION_ACCEPTED
	result_received.emit(result)
	return result

# ---------------------------------------------------------------------------
# Retry — drain the durable queue (call on reconnect / next launch)
# ---------------------------------------------------------------------------

# Re-attempt every queued submission in FIFO order. Each success is removed and
# its authoritative result emitted via `result_received`; failures stay queued
# for the next drain. Returns the results that succeeded this pass. Idempotent:
# a queued submission that already landed server-side returns its recorded result
# (one submission per session), so a double-send cannot double-count.
func flush_pending() -> Array:
	var applied: Array = []
	for submission in _queue.pending_submissions():
		var result: ScoreDTO.SubmissionResult = await _sessions.submit(submission)
		_last_error = _sessions.last_error()
		_last_code = _sessions.last_code()
		if result == null:
			# Still unreachable — keep it (and the rest) for the next drain.
			continue
		_queue.remove(submission.session_id)
		_last_result = result
		result_received.emit(result)
		applied.append(result)
	return applied

# ---------------------------------------------------------------------------
# Reads (the results screen / UI consume these)
# ---------------------------------------------------------------------------

func disposition() -> String:
	return _disposition

func is_ranked() -> bool:
	return _session != null

func session() -> SessionDTO.RankedSession:
	return _session

func last_result() -> ScoreDTO.SubmissionResult:
	return _last_result

func pending_count() -> int:
	return _queue.size()

func queue() -> SubmissionQueue:
	return _queue

func last_error() -> String:
	return _last_error

func last_code() -> String:
	return _last_code

func _reset_attempt() -> void:
	_session = null
	_last_result = null
	_disposition = DISPOSITION_IDLE
	_last_error = ""
	_last_code = ""
