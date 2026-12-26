# VisualizerRegistry — the factory/registry that turns a VisualizerMode string
# into a live `Visualizer` node (SPEC §7, Phase 5). This is how the host (and any
# preview tooling) instantiates "the mode this song asked for" without knowing
# which concrete class implements it — so the two visualizer build-agents can add
# their disjoint mode sets purely by dropping files in, never editing this file
# or the host.
#
# Resolution order for `create(mode)`:
#   1. an EXPLICITLY registered script/scene for that mode (register()); else
#   2. CONVENTION — a script at res://scripts/visualizer/<mode>_visualizer.gd
#      (or a scene at res://scenes/visualizer/<mode>_visualizer.tscn); else
#   3. the DEFAULT mode (bars) as a graceful fallback, with a warning.
#
# The fallback means an unimplemented mode never crashes a gameplay scene — it
# shows the default effect until its build-agent lands the file. `bars` is
# pre-registered to the Phase-2 reference implementation.
class_name VisualizerRegistry
extends RefCounted

const _SCRIPT_FMT := "res://scripts/visualizer/%s_visualizer.gd"
const _SCENE_FMT := "res://scenes/visualizer/%s_visualizer.tscn"

# mode -> resource path (a .gd Script or a .tscn PackedScene).
var _explicit: Dictionary = {}

func _init() -> void:
	# The reference implementation is always available.
	register(VisualizerMode.BARS, _SCENE_FMT % VisualizerMode.BARS)

# Explicitly bind a mode to a Script or PackedScene resource path.
func register(mode: String, resource_path: String) -> void:
	_explicit[mode] = resource_path

# True when `mode` can be instantiated to its OWN implementation (not just the
# fallback) — an explicit registration or a convention file exists.
func has_implementation(mode: String) -> bool:
	if _explicit.has(mode):
		return ResourceLoader.exists(_explicit[mode])
	return ResourceLoader.exists(_SCRIPT_FMT % mode) or ResourceLoader.exists(_SCENE_FMT % mode)

# Resolve the resource path a mode would load from (explicit → convention), or
# "" when nothing exists for it.
func resolve_path(mode: String) -> String:
	if _explicit.has(mode) and ResourceLoader.exists(_explicit[mode]):
		return _explicit[mode]
	var scene := _SCENE_FMT % mode
	if ResourceLoader.exists(scene):
		return scene
	var script := _SCRIPT_FMT % mode
	if ResourceLoader.exists(script):
		return script
	return ""

# Create a live Visualizer for `mode`. Falls back to the default (bars) when the
# requested mode has no implementation yet. Never returns null for a valid setup
# (the default is always present); returns null only if even bars is missing.
func create(mode: String) -> Visualizer:
	var normalized := VisualizerMode.normalize(mode)
	var node := _instantiate(resolve_path(normalized))
	if node == null and normalized != VisualizerMode.DEFAULT:
		push_warning("VisualizerRegistry: mode '%s' not implemented; falling back to '%s'" % [normalized, VisualizerMode.DEFAULT])
		node = _instantiate(resolve_path(VisualizerMode.DEFAULT))
	if node == null:
		push_warning("VisualizerRegistry: no implementation for the default mode; using the base Visualizer")
		node = Visualizer.new()
	return node

# The ten canonical modes (catalog order).
func modes() -> Array:
	return VisualizerMode.ALL.duplicate()

# Modes that currently have their OWN implementation present (diagnostics / a
# preview picker — so a UI can show which of the ten are live).
func implemented_modes() -> Array:
	var out: Array = []
	for m in VisualizerMode.ALL:
		if has_implementation(m):
			out.append(m)
	return out

func _instantiate(path: String) -> Visualizer:
	if path == "":
		return null
	var res := load(path)
	if res is PackedScene:
		return (res as PackedScene).instantiate() as Visualizer
	if res is Script:
		var obj = (res as Script).new()
		return obj as Visualizer
	return null
