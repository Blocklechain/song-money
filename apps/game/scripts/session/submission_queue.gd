# SubmissionQueue — durable, idempotent retry queue for ranked score submissions
# (SPEC §16 "submission queued/retried", §20 "the game needs no continuous
# connectivity … ranked submission may need a connection").
#
# WHY THIS EXISTS. A ranked session is opened once at play start and the whole
# tap log is submitted once at completion (SPEC §16/§20). If that one submit is
# interrupted — the device is offline, the request times out, or the app is
# killed between finishing a song and a successful POST /scores — the player's
# local result is still shown, and the submission is PERSISTED here so it can be
# retried later (on reconnect / next launch) without the player losing a ranked
# attempt. The server is the authority; this queue only guarantees the one
# allowed submission eventually reaches it.
#
# SAFETY / CORRECTNESS.
#   * WRITE-BEFORE-SEND. The coordinator enqueues (persisting to disk) BEFORE it
#     attempts the network submit, so a crash mid-submit never drops the attempt.
#   * IDEMPOTENT, deduped by `session_id`. Re-enqueuing the same session replaces
#     its entry (never duplicates it). The server side is also idempotent — one
#     submission per session (`score_submissions.session_id` UNIQUE) — so a retry
#     that actually succeeded server-side just returns the recorded result; the
#     client safely drops it from the queue on that success.
#   * DURABLE across restarts via a small JSON file under `user://`. The stored
#     entry is exactly the on-wire `ScoreSubmission` body (`{session_id,
#     input_events, client_reported}`), so a reconstructed submission is
#     byte-identical to what would have been sent originally.
#
# This is a `class_name` (a ranked-play flow / the RankedSessionClient instances
# it); it is not an autoload (project.godot is owned by the lead).
class_name SubmissionQueue
extends RefCounted

# Default persistence path. A ranked-play flow uses the default; tests inject a
# throwaway path so they never touch a real player's pending queue.
const DEFAULT_PATH := "user://ranked_submission_queue.json"

var _path: String = DEFAULT_PATH
# Ordered list of on-wire ScoreSubmission dicts ({session_id, input_events,
# client_reported}). FIFO: oldest attempt retried first.
var _entries: Array = []

func _init(path: String = DEFAULT_PATH) -> void:
	_path = path if path != "" else DEFAULT_PATH
	_load()

# ---------------------------------------------------------------------------
# Mutations (each persists synchronously — the queue is tiny, a few KB/entry)
# ---------------------------------------------------------------------------

# Enqueue one submission (write-before-send). Deduped by session_id: an existing
# entry for the same session is replaced in place (idempotent), never duplicated.
# Returns false when the submission is unusable (null / no session id).
func enqueue(submission: ScoreDTO.Submission) -> bool:
	if submission == null or submission.session_id == "":
		return false
	return enqueue_dict(submission.to_dict())

# Enqueue from a raw on-wire dict (used when reloading or reconstructing).
func enqueue_dict(body: Dictionary) -> bool:
	var sid := str(body.get("session_id", ""))
	if sid == "":
		return false
	var stored := _sanitize(body)
	var idx := _index_of(sid)
	if idx >= 0:
		_entries[idx] = stored
	else:
		_entries.append(stored)
	_save()
	return true

# Drop the entry for a session (called once the server has accepted it). No-op
# when absent, so a double-remove is safe.
func remove(session_id: String) -> void:
	var idx := _index_of(session_id)
	if idx >= 0:
		_entries.remove_at(idx)
		_save()

func clear() -> void:
	_entries.clear()
	_save()

# ---------------------------------------------------------------------------
# Reads
# ---------------------------------------------------------------------------

func size() -> int:
	return _entries.size()

func is_empty() -> bool:
	return _entries.is_empty()

func has(session_id: String) -> bool:
	return _index_of(session_id) >= 0

# The pending submissions as on-wire dicts (deep copies — callers cannot mutate
# the persisted buffer).
func pending_dicts() -> Array:
	var out: Array = []
	for e in _entries:
		out.append((e as Dictionary).duplicate(true))
	return out

# The pending submissions reconstructed as typed ScoreDTO.Submission objects, in
# FIFO order, ready to re-POST. Reconstruction is lossless (the stored dict is the
# original wire body).
func pending_submissions() -> Array:
	var out: Array = []
	for e in _entries:
		out.append(_submission_from_dict(e as Dictionary))
	return out

func path() -> String:
	return _path

# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------

func _index_of(session_id: String) -> int:
	for i in range(_entries.size()):
		if str((_entries[i] as Dictionary).get("session_id", "")) == session_id:
			return i
	return -1

# Keep only the three wire fields, and normalise them so a corrupt/partial file
# cannot inject surprising shapes downstream.
func _sanitize(body: Dictionary) -> Dictionary:
	var events: Array = []
	var raw_events = body.get("input_events", [])
	if raw_events is Array:
		for ev in raw_events:
			if ev is Dictionary:
				events.append({"lane": int(ev.get("lane", 0)), "t_ms": int(ev.get("t_ms", 0))})
	var client = body.get("client_reported", {})
	return {
		"session_id": str(body.get("session_id", "")),
		"input_events": events,
		"client_reported": client if client is Dictionary else {},
	}

func _submission_from_dict(body: Dictionary) -> ScoreDTO.Submission:
	var sub := ScoreDTO.Submission.new()
	sub.session_id = str(body.get("session_id", ""))
	sub.input_events = []
	for ev in (body.get("input_events", []) as Array):
		sub.input_events.append(ScoreDTO.TapEvent.from_dict(ev))
	# The stored client_reported uses the ClientReportedScore wire keys, which
	# from_summary reads directly (score/accuracy/max_combo/grade/full_combo/
	# perfect_play + judgment_counts).
	sub.client_reported = ScoreDTO.ClientReportedScore.from_summary(body.get("client_reported", {}))
	return sub

func _save() -> void:
	var f := FileAccess.open(_path, FileAccess.WRITE)
	if f == null:
		push_warning("SubmissionQueue: could not open %s for write (err %d)" % [_path, FileAccess.get_open_error()])
		return
	f.store_string(JSON.stringify(_entries))
	f.close()

func _load() -> void:
	_entries.clear()
	if not FileAccess.file_exists(_path):
		return
	var f := FileAccess.open(_path, FileAccess.READ)
	if f == null:
		return
	var text := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(text)
	if not (parsed is Array):
		# Corrupt/legacy file — start clean rather than crash a ranked flow.
		return
	for e in parsed:
		if e is Dictionary and str(e.get("session_id", "")) != "":
			_entries.append(_sanitize(e))
