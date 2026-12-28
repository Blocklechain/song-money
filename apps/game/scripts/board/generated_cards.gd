# GeneratedCards — the pool of locally AI-generated tracks (the ~2000+ songs made
# on this machine) that become collectible CARDS, unlocked from card packs earned
# in gameplay. The real pool is written by the provisioning step to
# res://data/generated_catalog.json (built from the batch manifest.jsonl); when it
# is absent a small built-in pool keeps the collection + packs functional + tested.
# Pure + tree-free: the pack opener, the collection UI and the tests share it.
class_name GeneratedCards
extends RefCounted

const CATALOG_JSON := "res://data/generated_catalog.json"

# Each: id (also the user://songs cache key), title, genre. Fallback sampler across
# genres so a fresh install can still open packs before provisioning runs.
const CATALOG := [
	{"id": "gen_00000", "title": "Neon Boss Rush", "genre": "video game boss theme"},
	{"id": "gen_00001", "title": "Midnight Breakbeat", "genre": "drum and bass"},
	{"id": "gen_00002", "title": "Dusty Keys", "genre": "lofi hip hop"},
	{"id": "gen_00003", "title": "Triumph Overture", "genre": "epic orchestral"},
	{"id": "gen_00004", "title": "Slap City", "genre": "funk"},
	{"id": "gen_00005", "title": "Pixel Sprint", "genre": "chiptune"},
	{"id": "gen_00006", "title": "Warehouse Pulse", "genre": "techno"},
	{"id": "gen_00007", "title": "Sunset Drive", "genre": "synthwave"},
	{"id": "gen_00008", "title": "Afterglow", "genre": "ambient"},
	{"id": "gen_00009", "title": "Low Rider Groove", "genre": "disco"},
	{"id": "gen_00010", "title": "Iron Riff", "genre": "metal"},
	{"id": "gen_00011", "title": "Blue Note Cafe", "genre": "jazz"},
]

static var _loaded: Array = []
static var _tried := false

static func all() -> Array:
	if not _tried:
		_tried = true
		_loaded = _load_json()
	return _loaded if not _loaded.is_empty() else CATALOG

static func _load_json() -> Array:
	if not FileAccess.file_exists(CATALOG_JSON):
		return []
	var data = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_JSON))
	if not (data is Array):
		return []
	var out: Array = []
	for row in data:
		if row is Dictionary and row.has("id") and row.has("title"):
			out.append({"id": String(row["id"]), "title": String(row["title"]),
				"genre": String(row.get("genre", ""))})
	return out

static func count() -> int:
	return all().size()

static func by_id(id: String) -> Dictionary:
	for row in all():
		if String(row["id"]) == id:
			return row
	return {"id": id, "title": id, "genre": ""}

static func title_for(id: String) -> String:
	return String(by_id(id).get("title", id))
