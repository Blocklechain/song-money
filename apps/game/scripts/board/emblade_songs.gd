# EmbladeSongs — the catalog of Emblade's own tracks that power the board's
# "Emblade's Challenge" squares (T_CHALLENGE). Each entry is one real track the
# player can be challenged to perform; landing on a challenge square picks one
# (deterministically, from the board seed + roll nonce) and launches it as a full
# rhythm CHALLENGE level via the normal song pipeline (GameFlow.pending_song_id →
# game.gd._load_song reads user://songs/<id>/<difficulty>.json + audio.ogg).
#
# The baked CATALOG below is the always-present fallback. The full catalogue (every
# track pulled from soundcloud.com/emblade) is written by the provisioning step to
# res://data/emblade_catalog.json; when that file exists it REPLACES the baked list
# at runtime. Pure + tree-free so the board, the launcher and the tests share it.
class_name EmbladeSongs
extends RefCounted

const CATALOG_JSON := "res://data/emblade_catalog.json"

# id = SoundCloud track id (also the user://songs/<id> cache key). Title = display.
const CATALOG := [
	{"id": "emblade_2437888917", "title": "rush"},
	{"id": "emblade_2430524280", "title": "ethereal"},
	{"id": "emblade_2430524064", "title": "ordinary"},
	{"id": "emblade_2430523608", "title": "your vibe"},
	{"id": "emblade_2415808530", "title": "obsidian"},
	{"id": "emblade_2415807744", "title": "red roses"},
	{"id": "emblade_2410227345", "title": "free"},
	{"id": "emblade_2384161716", "title": "tears under the moonlight"},
	{"id": "emblade_2381424048", "title": "sleep"},
	{"id": "emblade_2377738694", "title": "loop"},
	{"id": "emblade_2374666367", "title": "hardware"},
	{"id": "emblade_2371602503", "title": "smile"},
	{"id": "emblade_2362489811", "title": "come around"},
	{"id": "emblade_2349055169", "title": "tell me what's real"},
	{"id": "emblade_2307545894", "title": "never ever"},
	{"id": "emblade_2262107009", "title": "sun is setting"},
	{"id": "emblade_2244856898", "title": "you are wonderful"},
	{"id": "emblade_2228879804", "title": "ghosts"},
	{"id": "emblade_2215670468", "title": "heard of me?"},
	{"id": "emblade_2215654952", "title": "fairytale"},
]

# Runtime-loaded full catalogue (res://data/emblade_catalog.json), cached once.
static var _loaded: Array = []
static var _tried := false

# Every challenge track: the provisioned full set when present, else the baked list.
static func all() -> Array:
	if not _tried:
		_tried = true
		_loaded = _load_json()
	return _loaded if not _loaded.is_empty() else CATALOG

static func _load_json() -> Array:
	if not FileAccess.file_exists(CATALOG_JSON):
		return []
	var txt := FileAccess.get_file_as_string(CATALOG_JSON)
	var data = JSON.parse_string(txt)
	if not (data is Array):
		return []
	var out: Array = []
	for row in data:
		if row is Dictionary and row.has("id") and row.has("title"):
			out.append({"id": String(row["id"]), "title": String(row["title"])})
	return out

static func count() -> int:
	return all().size()

static func is_available() -> bool:
	return count() > 0

static func by_index(i: int) -> Dictionary:
	var c := all()
	if c.is_empty():
		return {"id": "", "title": ""}
	return c[((i % c.size()) + c.size()) % c.size()]

# Deterministic pick from a seed (board generation_seed combined with roll nonce),
# so the same landing always challenges the same track across sessions/devices.
static func pick(seed: int) -> Dictionary:
	var c := all()
	if c.is_empty():
		return {"id": "", "title": ""}
	var h: int = (abs(seed) * 2654435761) & 0x7fffffff
	return c[h % c.size()]

static func title_for(id: String) -> String:
	for row in all():
		if String(row["id"]) == id:
			return String(row["title"])
	return id
