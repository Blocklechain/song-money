# CalibrationStore (autoload singleton) — owns the player's persisted GameConfig
# (SPEC §5). Reads/writes user://calibration.json and broadcasts changes on
# SignalBus.calibration_changed so the Conductor and UI stay in sync.
#
# Registered as the autoload `CalibrationStore`. No `class_name` (would collide
# with the autoload global). Access it as `CalibrationStore`.
#
# This is fully implemented and owned by the architecture lead. It initialises
# before Conductor/Judge/ScoreKeeper/GameFlow (autoload order in project.godot)
# so those subsystems can read calibration in their own `_ready`.
extends Node

const SAVE_PATH := "user://calibration.json"

var config: GameConfig

func _ready() -> void:
	load_config()

# --- Persistence -----------------------------------------------------------

func load_config() -> void:
	config = GameConfig.new()
	if FileAccess.file_exists(SAVE_PATH):
		var text := FileAccess.get_file_as_string(SAVE_PATH)
		if not text.is_empty():
			var json := JSON.new()
			if json.parse(text) == OK and typeof(json.data) == TYPE_DICTIONARY:
				config.apply_dict(json.data)
			else:
				push_warning("CalibrationStore: calibration.json corrupt; using defaults")
	_broadcast()

func save_config() -> bool:
	config.clamp_values()
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_error("CalibrationStore: cannot open %s for write (error %d)" % [SAVE_PATH, FileAccess.get_open_error()])
		return false
	file.store_string(JSON.stringify(config.to_dict(), "\t"))
	file.close()
	return true

# --- Mutators (persist + broadcast) ----------------------------------------

func set_audio_latency_ms(value: float) -> void:
	config.audio_latency_ms = value
	_commit()

func set_visual_offset_ms(value: float) -> void:
	config.visual_offset_ms = value
	_commit()

func set_note_speed(value: float) -> void:
	config.note_speed = value
	_commit()

func set_reduced_effects(value: bool) -> void:
	config.reduced_effects = value
	_commit()

# Resets to factory defaults and persists.
func reset() -> void:
	config = GameConfig.new()
	_commit()

# --- Convenience reads used by the Conductor (SPEC §5) ---------------------

func audio_latency_ms() -> float:
	return config.audio_latency_ms

func visual_offset_ms() -> float:
	return config.visual_offset_ms

func note_speed() -> float:
	return config.note_speed

# --- internals -------------------------------------------------------------

func _commit() -> void:
	save_config()
	_broadcast()

func _broadcast() -> void:
	# SignalBus initialises before CalibrationStore in autoload order, so when we
	# run live as the autoload it is always available. A unit test, though,
	# exercises CalibrationStore as a throwaway instance that is NEVER added to the
	# scene tree; an absolute `get_node_or_null("/root/SignalBus")` from an
	# out-of-tree node prints `ERROR: Can't use get_node() with absolute paths from
	# outside the active scene tree`. Resolve the autoload tree-safely instead.
	var bus := _signal_bus()
	if bus != null:
		bus.calibration_changed.emit(config)

# Reaches the SignalBus autoload without tripping the absolute-path error. When
# we are in the tree the live autoload hangs off the same root; when we are not
# (an isolated unit-test instance), we reach it through the main-loop root with a
# relative lookup. Returns null when there is no SignalBus (fully isolated math
# tests), in which case the broadcast is simply a no-op.
func _signal_bus() -> Node:
	if is_inside_tree():
		return get_node_or_null(^"/root/SignalBus")
	var loop := Engine.get_main_loop()
	if loop is SceneTree and loop.root != null:
		return loop.root.get_node_or_null(^"SignalBus")
	return null
