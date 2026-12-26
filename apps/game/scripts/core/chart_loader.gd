# ChartLoader — parses a Phase-1 chart JSON file/string into a Chart, enforcing
# every validity rule from docs/CHART_FORMAT.md (SPEC §6).
#
# The device NEVER trusts an unvalidated chart (CHART_FORMAT.md §"Validity rules").
# Every entry point returns a result Dictionary so callers get a precise error
# instead of a half-built object:
#     { "ok": bool, "chart": Chart|null, "error": String }
#
# Validity rules enforced (mirroring packages/contracts Chart.superRefine):
#   1. note_count == notes.length
#   2. lanes == 4; every lane in 0..3
#   3. every t_ms in 0..audio_duration_ms
#   4. holds: t_ms + d_ms <= audio_duration_ms
#   5. notes sorted ascending by t_ms
#   6. no duplicate note at the same (t_ms, lane)
#   7. content_hash is 64 lowercase hex chars (when present)
#   plus: difficulty and kind are valid contract enum values.
class_name ChartLoader
extends RefCounted

const _HEX64 := "^[0-9a-f]{64}$"

static func _ok(chart: Chart) -> Dictionary:
	return {"ok": true, "chart": chart, "error": ""}

static func _err(message: String) -> Dictionary:
	return {"ok": false, "chart": null, "error": message}

# Loads and validates a chart from a res:// or user:// path.
static func load_from_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return _err("chart file not found: %s" % path)
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		var code := FileAccess.get_open_error()
		return _err("could not read chart file (error %d): %s" % [code, path])
	return parse(text)

# Parses and validates a chart from a JSON string.
static func parse(json_text: String) -> Dictionary:
	var json := JSON.new()
	var parse_err := json.parse(json_text)
	if parse_err != OK:
		return _err("invalid JSON at line %d: %s" % [json.get_error_line(), json.get_error_message()])
	var data = json.data
	if typeof(data) != TYPE_DICTIONARY:
		return _err("chart root must be a JSON object")
	return from_dict(data)

# Builds and validates a Chart from a parsed dictionary.
static func from_dict(data: Dictionary) -> Dictionary:
	var required := [
		"chart_id", "song_id", "difficulty", "algorithm_version", "chart_version",
		"audio_duration_ms", "offset_ms", "lanes", "notes", "max_score", "note_count",
	]
	for key in required:
		if not data.has(key):
			return _err("missing required field: %s" % key)

	var chart := Chart.new()
	chart.chart_id = String(data["chart_id"])
	chart.song_id = String(data["song_id"])
	chart.difficulty = String(data["difficulty"])
	chart.algorithm_version = String(data["algorithm_version"])
	chart.chart_version = int(data["chart_version"])
	chart.audio_duration_ms = int(data["audio_duration_ms"])
	chart.offset_ms = int(data["offset_ms"])
	chart.lanes = int(data["lanes"])
	chart.max_score = int(data["max_score"])
	chart.note_count = int(data["note_count"])
	chart.content_hash = String(data.get("content_hash", ""))

	# Header-level validity.
	if not Difficulty.is_valid(chart.difficulty):
		return _err("invalid difficulty: '%s'" % chart.difficulty)
	if chart.algorithm_version.is_empty():
		return _err("algorithm_version must not be empty")
	if chart.chart_version < 1:
		return _err("chart_version must be >= 1")
	if chart.audio_duration_ms < 1:
		return _err("audio_duration_ms must be >= 1")
	# Rule 2 (lanes).
	if chart.lanes != Chart.LANE_COUNT:
		return _err("lanes must be %d (got %d)" % [Chart.LANE_COUNT, chart.lanes])
	if chart.max_score < 0:
		return _err("max_score must be >= 0")
	# Rule 7 (content_hash format) — only when present.
	if not chart.content_hash.is_empty():
		var re := RegEx.new()
		re.compile(_HEX64)
		if re.search(chart.content_hash) == null:
			return _err("content_hash must be 64 lowercase hex chars")

	if typeof(data["notes"]) != TYPE_ARRAY:
		return _err("notes must be an array")
	var raw_notes: Array = data["notes"]

	# Rule 1 (note_count).
	if chart.note_count != raw_notes.size():
		return _err("note_count (%d) != notes.length (%d)" % [chart.note_count, raw_notes.size()])

	var seen := {}
	var previous_t := -1
	for i in raw_notes.size():
		if typeof(raw_notes[i]) != TYPE_DICTIONARY:
			return _err("notes[%d] must be an object" % i)
		var note := ChartNote.from_dict(raw_notes[i])
		if note == null:
			return _err("notes[%d] missing t_ms/lane/kind" % i)
		# kind.
		if not NoteKind.is_valid(note.kind):
			return _err("notes[%d]: invalid kind '%s'" % [i, note.kind])
		# Rule 2 (lane bounds).
		if note.lane < 0 or note.lane > Chart.LANE_COUNT - 1:
			return _err("notes[%d]: lane %d out of range 0..%d" % [i, note.lane, Chart.LANE_COUNT - 1])
		# t_ms bounds.
		if note.t_ms < 0:
			return _err("notes[%d]: t_ms must be >= 0" % i)
		# Rule 3 (within audio).
		if note.t_ms > chart.audio_duration_ms:
			return _err("notes[%d]: t_ms %d past audio_duration_ms %d" % [i, note.t_ms, chart.audio_duration_ms])
		# d_ms / Rule 4 (hold within audio).
		if note.d_ms < 0:
			return _err("notes[%d]: d_ms must be >= 0" % i)
		if note.end_ms() > chart.audio_duration_ms:
			return _err("notes[%d]: hold ends at %d past audio_duration_ms %d" % [i, note.end_ms(), chart.audio_duration_ms])
		# Rule 5 (sorted ascending by t_ms).
		if note.t_ms < previous_t:
			return _err("notes[%d]: out of order (t_ms %d < previous %d)" % [i, note.t_ms, previous_t])
		previous_t = note.t_ms
		# Rule 6 (no duplicate (t_ms, lane)).
		var key := "%d:%d" % [note.t_ms, note.lane]
		if seen.has(key):
			return _err("notes[%d]: duplicate note at t_ms=%d lane=%d" % [i, note.t_ms, note.lane])
		seen[key] = true
		chart.notes.append(note)

	return _ok(chart)
