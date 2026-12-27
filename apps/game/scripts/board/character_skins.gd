# CharacterSkins — the player token's changeable look, unlocked through play.
# Pure/data + a tree-free mesh builder, so it is headless-testable and reusable by
# the World Board. Unlock predicates read only BoardState, so progress drives them.
class_name CharacterSkins
extends RefCounted

# Catalog order = display + cycle order. Each: id, name, shape, color, emission,
# and a one-line unlock requirement (shown when still locked).
const CATALOG := [
	{"id": "orb",   "name": "Pulse Orb",  "shape": "sphere",  "color": "#ffffff", "glow": "#4cc9f0", "energy": 1.6, "unlock": "Starter"},
	{"id": "cube",  "name": "Beat Cube",  "shape": "cube",    "color": "#ff2d95", "glow": "#ff2d95", "energy": 1.4, "unlock": "Complete 1 board"},
	{"id": "star",  "name": "Star Token", "shape": "prism",   "color": "#ffd166", "glow": "#ffd166", "energy": 1.8, "unlock": "Max every landmark on a board"},
	{"id": "prism", "name": "Prism",      "shape": "prism",   "color": "#7b2ff7", "glow": "#b06bff", "energy": 2.0, "unlock": "Complete 3 boards"},
	{"id": "gold",  "name": "Gold Orb",   "shape": "capsule", "color": "#ffd700", "glow": "#ffcc00", "energy": 2.4, "unlock": "Complete 5 boards"},
]

static func by_id(id: String) -> Dictionary:
	for s in CATALOG:
		if s.id == id:
			return s
	return CATALOG[0]

static func ids() -> Array:
	return CATALOG.map(func(s): return s.id)

# Is `id` earned for this state? Unlock rules read only BoardState progress.
static func is_unlocked(id: String, state) -> bool:
	var completed := int(state.completed_board_ids.size())
	match id:
		"orb": return true
		"cube": return completed >= 1
		"star": return state.completion_fraction() >= 1.0 or completed >= 1
		"prism": return completed >= 3
		"gold": return completed >= 5
	return false

# Auto-unlock any newly-earned skins into the state. Returns the newly unlocked ids.
static func refresh(state) -> Array:
	var gained: Array = []
	for s in CATALOG:
		if is_unlocked(s.id, state) and not state.is_skin_unlocked(s.id):
			state.unlock_skin(s.id)
			gained.append(s.id)
	return gained

# The next unlocked skin id after `current` (for the cycle button); wraps around.
static func next_unlocked(current: String, state) -> String:
	var order: Array = ids()
	var start := maxi(0, order.find(current))
	for step in range(1, order.size() + 1):
		var cand: String = order[(start + step) % order.size()]
		if state.is_skin_unlocked(cand):
			return cand
	return current

# Build the token visual (a Node3D with a mesh + light) for a skin. Tree-free.
static func build_token(id: String) -> Node3D:
	var skin := by_id(id)
	var root := Node3D.new()
	root.name = "PlayerToken"
	var mi := MeshInstance3D.new()
	mi.name = "SkinMesh"
	mi.mesh = _mesh_for(String(skin.shape))
	var col := Color(String(skin.color))
	var glow := Color(String(skin.glow))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.metallic = 0.6
	mat.roughness = 0.15
	mat.emission_enabled = true
	mat.emission = glow
	mat.emission_energy_multiplier = float(skin.energy)
	mi.material_override = mat
	root.add_child(mi)
	var lamp := OmniLight3D.new()
	lamp.light_color = glow
	lamp.light_energy = 1.8
	lamp.omni_range = 4.5
	root.add_child(lamp)
	return root

static func _mesh_for(shape: String) -> Mesh:
	match shape:
		"cube":
			var b := BoxMesh.new()
			b.size = Vector3(0.7, 0.7, 0.7)
			return b
		"prism":
			var p := PrismMesh.new()
			p.size = Vector3(0.8, 0.9, 0.8)
			return p
		"capsule":
			var c := CapsuleMesh.new()
			c.radius = 0.38
			c.height = 1.0
			return c
		_:
			var s := SphereMesh.new()
			s.radius = 0.4
			s.height = 0.8
			return s
