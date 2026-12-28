# CardPacks — pack definitions + the pure, deterministic opener that turns a pack
# into a handful of generated-song cards (GeneratedCards). Packs are earned through
# gameplay (completing boards, Emblade challenges, weekly leaderboard rewards) and
# opened from the Collection. Opening prefers cards the player does NOT already own,
# so packs keep expanding the collection until the pool is exhausted (then dupes are
# allowed so a pack is never empty). Pure + seed-driven → same seed, same contents.
class_name CardPacks
extends RefCounted

# Pack kinds → how many cards they grant. Bigger packs come from bigger rewards.
const PACKS := {
	"starter": {"name": "Starter Pack", "size": 3},
	"standard": {"name": "Card Pack", "size": 5},
	"premium": {"name": "Premium Pack", "size": 8},
	"legendary": {"name": "Legendary Pack", "size": 12},
}

const DEFAULT_KIND := "standard"

static func size_for(kind: String) -> int:
	return int((PACKS.get(kind, PACKS[DEFAULT_KIND]) as Dictionary).get("size", 5))

static func name_for(kind: String) -> String:
	return String((PACKS.get(kind, PACKS[DEFAULT_KIND]) as Dictionary).get("name", "Card Pack"))

# Open a pack: return up to `size_for(kind)` generated-card ids, preferring ids not
# in `owned`. Deterministic in `seed` (so an opening animation and the grant agree).
# `pool` defaults to the full GeneratedCards catalog; injectable for tests.
static func open(kind: String, seed: int, owned: Array, pool: Array = []) -> Array:
	var cards: Array = pool if not pool.is_empty() else GeneratedCards.all()
	if cards.is_empty():
		return []
	var ids: Array = []
	for row in cards:
		ids.append(String((row as Dictionary)["id"]))
	var owned_set := {}
	for o in owned:
		owned_set[String(o)] = true
	# Deterministic shuffle via an LCG seeded by `seed`.
	var h: int = (abs(seed) * 2654435761 + 1013904223) & 0x7fffffff
	var order := ids.duplicate()
	for i in range(order.size() - 1, 0, -1):
		h = (h * 1103515245 + 12345) & 0x7fffffff
		var j := h % (i + 1)
		var tmp = order[i]; order[i] = order[j]; order[j] = tmp
	var want := size_for(kind)
	var out: Array = []
	# First pass: only unowned.
	for id in order:
		if out.size() >= want:
			break
		if not owned_set.has(id):
			out.append(id)
	# Top up with dupes only if the pool of unowned was too small.
	if out.size() < want:
		for id in order:
			if out.size() >= want:
				break
			if not out.has(id):
				out.append(id)
	return out
