# PersonalBestStore — a LOCAL, PLACEHOLDER personal-best store for Phase 2
# (SPEC §4 personal-best comparison).
#
# Phase 2 has no accounts/network, so the Results screen compares against a
# best score kept per (chart_id, difficulty) in a small user:// JSON file. This
# is intentionally local and non-authoritative: the real personal best and
# leaderboard position are server-recomputed and arrive in Phase 3/4 (SPEC §16).
# When that lands, this store is replaced by a network-backed read — the
# Results screen already consumes it through ResultsData's `previous_best` slot,
# so no UI change is needed.
#
# IO is confined to load()/save(); all logic is otherwise pure, and the save
# path is injectable so the headless test never touches a real user profile.
class_name PersonalBestStore
extends RefCounted

const DEFAULT_PATH := "user://personal_bests.json"

var _path: String
var _data: Dictionary = {}

func _init(path: String = DEFAULT_PATH) -> void:
	_path = path
	_load()

# Composite key so the same song's three difficulty charts track separately.
static func _key(chart_id: String, difficulty: String) -> String:
	return "%s|%s" % [chart_id, difficulty]

# Returns the stored best score for this chart+difficulty, or -1 when none.
func best_for(chart_id: String, difficulty: String) -> int:
	if chart_id.is_empty():
		return -1
	return int(_data.get(_key(chart_id, difficulty), -1))

# Records an attempt. Returns {"is_new_best": bool, "previous": int, "best": int}.
# Only persists when the score beats the stored best (or none existed).
func record(chart_id: String, difficulty: String, score: int) -> Dictionary:
	var previous := best_for(chart_id, difficulty)
	var is_new_best := score > previous   # previous == -1 => any score is a best
	if is_new_best:
		_data[_key(chart_id, difficulty)] = score
		_save()
	return {
		"is_new_best": is_new_best,
		"previous": previous,
		"best": best_for(chart_id, difficulty),
	}

func clear() -> void:
	_data.clear()
	_save()

# --- IO (the only impure part) ---------------------------------------------

func _load() -> void:
	_data = {}
	if not FileAccess.file_exists(_path):
		return
	var text := FileAccess.get_file_as_string(_path)
	if text.is_empty():
		return
	var json := JSON.new()
	if json.parse(text) == OK and typeof(json.data) == TYPE_DICTIONARY:
		for k in (json.data as Dictionary).keys():
			_data[String(k)] = int((json.data as Dictionary)[k])
	else:
		push_warning("PersonalBestStore: %s corrupt; ignoring" % _path)

func _save() -> void:
	var file := FileAccess.open(_path, FileAccess.WRITE)
	if file == null:
		push_warning("PersonalBestStore: cannot write %s (error %d)" % [_path, FileAccess.get_open_error()])
		return
	file.store_string(JSON.stringify(_data, "\t"))
	file.close()
