# HunyuanAssets — the seam between the fully-owned procedural meshes and the
# optional Tencent Hunyuan3D-generated GLB hero models.
#
# A caller asks for a model by id. It gets an instanced GLB scene ONLY when:
#   * the device region is inside the licensed Territory (TerritoryGate), AND
#   * the GLB has actually been generated + imported at the expected path.
# Otherwise it gets null and must fall back to its procedural mesh. This keeps
# the game fully playable with zero third-party assets, and guarantees no Hunyuan
# Output is ever displayed to an EU/UK/SK user (license Territory restriction).
#
# GLBs live under res://assets/models/hunyuan/<id>.glb and are generated offline
# by tools/hunyuan/ (see THIRD_PARTY_NOTICES.md). They are NOT required to build
# or ship the game.
class_name HunyuanAssets
extends RefCounted

const DIR := "res://assets/models/hunyuan/"

static func path_for(id: String) -> String:
	return "%s%s.glb" % [DIR, id]

# True when the Hunyuan GLB for `id` may be loaded AND exists.
static func available(id: String) -> bool:
	if not TerritoryGate.hunyuan_allowed():
		return false
	return ResourceLoader.exists(path_for(id))

# Returns an instanced Node3D for the model, or null (caller uses procedural).
static func instance(id: String) -> Node3D:
	if not available(id):
		return null
	var res := ResourceLoader.load(path_for(id))
	if res is PackedScene:
		return (res as PackedScene).instantiate() as Node3D
	if res is Mesh:
		var mi := MeshInstance3D.new()
		mi.mesh = res
		return mi
	return null
