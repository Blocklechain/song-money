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
# A fully-built landmark "pops" from the tinted shape-only mesh to a baked-texture
# variant exported alongside it as <id>_tex.glb (Hunyuan paint pass). The textured
# model carries its own albedo, so callers must NOT re-paint it (_paint_hero).
const TEX_SUFFIX := "_tex"

static func path_for(id: String) -> String:
	return "%s%s.glb" % [DIR, id]

static func path_for_textured(id: String) -> String:
	return "%s%s%s.glb" % [DIR, id, TEX_SUFFIX]

# True when the Hunyuan GLB for `id` may be loaded AND exists.
static func available(id: String) -> bool:
	if not TerritoryGate.hunyuan_allowed():
		return false
	return ResourceLoader.exists(path_for(id))

# True when a baked-texture variant (<id>_tex.glb) may be loaded AND exists.
static func available_textured(id: String) -> bool:
	if not TerritoryGate.hunyuan_allowed():
		return false
	return ResourceLoader.exists(path_for_textured(id))

static func _instance_path(p: String) -> Node3D:
	var res := ResourceLoader.load(p)
	if res is PackedScene:
		return (res as PackedScene).instantiate() as Node3D
	if res is Mesh:
		var mi := MeshInstance3D.new()
		mi.mesh = res
		return mi
	return null

# Returns an instanced Node3D for the model, or null (caller uses procedural).
static func instance(id: String) -> Node3D:
	if not available(id):
		return null
	return _instance_path(path_for(id))

# The baked-texture variant, or null. Caller must not re-paint this (it has albedo).
static func instance_textured(id: String) -> Node3D:
	if not available_textured(id):
		return null
	return _instance_path(path_for_textured(id))
