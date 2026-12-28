# DiceTypes — the player's equippable dice, unlocked through play. Pure/data +
# tree-free like CharacterSkins, so the loadout menu, the 3D dice and the headless
# tests all share one source of truth. Each type changes how far you move (face
# values + how many dice) and how the dice look.
#
# A die always has 6 physical faces; `faces` lists the 6 pip values (in the fixed
# face order used by WorldBoard._die_faces: up, down, +x, -x, +z, -z). `count` is
# how many dice are thrown; a roll's steps = the sum of the top faces.
class_name DiceTypes
extends RefCounted

# Catalog order = display order. Each: id, name, desc, count, faces[6], color,
# glow, and a one-line unlock requirement (shown when still locked).
const CATALOG := [
	{"id": "standard", "name": "Classic Dice", "desc": "Two honest six-sided dice.",
		"count": 2, "faces": [1, 6, 2, 5, 3, 4], "color": "#fffdf5", "glow": "#4cc9f0",
		"unlock": "Starter"},
	{"id": "swift", "name": "Swift Die", "desc": "One die, bigger single leaps (2–7).",
		"count": 1, "faces": [2, 7, 3, 6, 4, 5], "color": "#8be9fd", "glow": "#4cc9f0",
		"unlock": "Complete 1 board"},
	{"id": "lucky", "name": "Lucky Dice", "desc": "Two dice, never a 1 — luck runs high.",
		"count": 2, "faces": [2, 6, 3, 6, 4, 5], "color": "#ffd700", "glow": "#ffcc00",
		"unlock": "Complete 2 boards"},
	{"id": "power", "name": "Power Dice", "desc": "Two heavy dice, long strides (3–8).",
		"count": 2, "faces": [3, 8, 4, 7, 5, 6], "color": "#ff2d95", "glow": "#ff2d95",
		"unlock": "Complete 3 boards"},
	{"id": "mega", "name": "Mega Die", "desc": "One huge die — monster single jumps (5–10).",
		"count": 1, "faces": [5, 10, 6, 9, 7, 8], "color": "#ff9f1c", "glow": "#ffb703",
		"unlock": "Complete 5 boards"},
	{"id": "even", "name": "Even Keel", "desc": "Two dice of only even steps — steady, never odd.",
		"count": 2, "faces": [2, 8, 4, 6, 2, 8], "color": "#2ec4b6", "glow": "#80ffd1",
		"unlock": "Complete 4 boards"},
	{"id": "arc", "name": "Arc Dice", "desc": "Two wide dice, huge spread (1–9).",
		"count": 2, "faces": [1, 9, 3, 7, 2, 8], "color": "#b06bff", "glow": "#c8b6ff",
		"unlock": "Complete 6 boards"},
	{"id": "chaos", "name": "Chaos Die", "desc": "One wild die — anything from 1 to 12.",
		"count": 1, "faces": [1, 12, 3, 10, 5, 8], "color": "#ff2d95", "glow": "#ffd166",
		"unlock": "Complete 8 boards"},
]

const DEFAULT_ID := "standard"

static func by_id(id: String) -> Dictionary:
	for d in CATALOG:
		if d.id == id:
			return d
	return CATALOG[0]

static func ids() -> Array:
	return CATALOG.map(func(d): return d.id)

# The 6 pip values for `id`, in WorldBoard._die_faces order. Always 6 entries.
static func faces_for(id: String) -> Array:
	var f: Array = by_id(id).faces
	return f.duplicate()

# How many dice this type throws (1 or 2).
static func count_for(id: String) -> int:
	return int(by_id(id).count)

static func color_for(id: String) -> Color:
	return Color(String(by_id(id).color))

static func glow_for(id: String) -> Color:
	return Color(String(by_id(id).glow))

# Is `id` earned for this state? Unlock rules read only BoardState progress, so
# they stay deterministic + server-mirrorable (same shape as CharacterSkins).
static func is_unlocked(id: String, state) -> bool:
	var completed := int(state.completed_board_ids.size())
	match id:
		"standard": return true
		"swift": return completed >= 1
		"lucky": return completed >= 2
		"power": return completed >= 3
		"even": return completed >= 4
		"mega": return completed >= 5
		"arc": return completed >= 6
		"chaos": return completed >= 8
	return false

# Auto-unlock any newly-earned dice into the state. Returns the newly unlocked ids.
static func refresh(state) -> Array:
	var gained: Array = []
	for d in CATALOG:
		if is_unlocked(d.id, state) and not state.is_dice_unlocked(d.id):
			state.unlock_dice(d.id)
			gained.append(d.id)
	return gained
