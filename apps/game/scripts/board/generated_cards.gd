# GeneratedCards — the pool of collectible song CARDS, unlocked from card packs
# earned in gameplay and replayable (as 60-second clips) from the Collection.
#
# NOTE: the collectible pool is now Emblade's own catalogue (EmbladeSongs), NOT
# AI-generated tracks. The AI-song generation was dropped; every card is one of
# Emblade's songs, played back as a 60-second clip (the board's "play-song" clip),
# while the full track is reserved for Emblade's Challenge squares. The class name
# is kept as a thin compatibility seam over [EmbladeSongs] so the pack opener, the
# collection UI and the tests keep their existing call sites.
# Pure + tree-free: the pack opener, the collection UI and the tests share it.
class_name GeneratedCards
extends RefCounted

# Every collectible card: Emblade's full catalogue (provisioned set when present,
# else the baked list). Shape {id, title, genre} — genre is "" (Emblade entries
# carry no genre) but kept so existing collection/pack call sites are unchanged.
static func all() -> Array:
	var out: Array = []
	for row in EmbladeSongs.all():
		out.append({
			"id": String((row as Dictionary)["id"]),
			"title": String((row as Dictionary).get("title", "")),
			"genre": "",
		})
	return out

static func count() -> int:
	return EmbladeSongs.count()

static func by_id(id: String) -> Dictionary:
	for row in all():
		if String(row["id"]) == id:
			return row
	return {"id": id, "title": EmbladeSongs.title_for(id), "genre": ""}

static func title_for(id: String) -> String:
	return EmbladeSongs.title_for(id)
