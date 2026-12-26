# TourSongPicker — the "random song to beat" chooser for a World Tour gig
# (docs/design/world-tour-meta.md §3.5; Phase F). Pure + deterministic: given the
# player's catalog, a gig context, and a seed, it picks ONE song and scales the
# difficulty by the tile + city tier + headliner. Deterministic by seed so the
# board + a retry land on the same gig.
#
# Songs are plain dicts { song_id, title, difficulties:[ascending easy→hard] } so
# the picker is decoupled from the catalog DTO (the board adapts CatalogDTO.Song).
class_name TourSongPicker
extends RefCounted

const ORDER := [Difficulty.EASY, Difficulty.MEDIUM, Difficulty.HARD]

# Returns { song_id, title, difficulty }, or {} when no playable song exists
# (caller falls back to the bundled fixture but still scales difficulty).
static func pick(songs: Array, ctx: Dictionary, seed: int) -> Dictionary:
	var pool: Array = []
	for s in songs:
		if _diffs_of(s).size() > 0:
			pool.append(s)
	if pool.is_empty():
		return {}
	var st := TourRoll.seed_state(seed)
	var idx: int = int(floor(TourRoll.next_(st) * pool.size())) % pool.size()
	var song: Dictionary = pool[idx]
	return {
		"song_id": String(song.get("song_id", "")),
		"title": String(song.get("title", "")),
		"difficulty": scaled_difficulty(_diffs_of(song), ctx),
	}

# The target difficulty for a gig, clamped to what the song actually offers.
# tile difficulty is the base; a headliner bumps +1; city tier raises the floor.
static func scaled_difficulty(available: Array, ctx: Dictionary) -> String:
	var base: int = ORDER.find(String(ctx.get("difficulty", Difficulty.MEDIUM)))
	if base < 0:
		base = 1
	var bumps := 0
	if bool(ctx.get("is_headliner", false)):
		bumps += 1
	bumps += maxi(0, int(ctx.get("city_tier", 1)) - 1)
	var target: int = clampi(base + bumps, 0, ORDER.size() - 1)
	if available.is_empty():
		return ORDER[target]
	return _closest_available(available, target)

# The available difficulty whose ORDER index is nearest `target` (ties → harder).
static func _closest_available(available: Array, target: int) -> String:
	var best := ""
	var best_dist := 999
	for d in ORDER:   # iterate low→high so ties resolve to the HIGHER (later) one
		if not available.has(d):
			continue
		var dist: int = absi(ORDER.find(d) - target)
		if dist <= best_dist:
			best_dist = dist
			best = d
	return best if best != "" else ORDER[target]

static func _diffs_of(song) -> Array:
	if song is Dictionary:
		var out: Array = []
		for v in song.get("difficulties", []):
			out.append(String(v))
		return out
	return []
