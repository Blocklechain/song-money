# VisualizerHost — the single mount point a gameplay scene adds to host the
# reactive visualizer (SPEC §7, Phase 5). It is the piece that makes "shared
# audio-analysis inputs, computed once" real:
#
#   * it owns the ONE VisualizerFrameSource (the single AudioEffectSpectrumAnalyzer
#     tap), computes ONE VisualizerFrame per rendered frame, and pushes that SAME
#     frame to whichever mode is active — so swapping modes never changes the
#     inputs, and no mode re-analyzes audio;
#   * it creates the active mode through VisualizerRegistry.create(mode), so a
#     per-song VisualizerConfig picks any of the ten (unimplemented → graceful
#     bars fallback);
#   * it subscribes the frame source to the Conductor `beat` pulse (via SignalBus)
#     and re-reads player settings on the calibration toggle;
#   * it sits BEHIND gameplay (z_index pinned, input ignored) so it never touches
#     readability, sync or input (SPEC §7).
#
# A gameplay scene replaces a direct per-mode mount with:
#     var host := VisualizerHost.new()
#     add_child(host)                      # (first child → drawn behind)
#     host.set_runtime_config(cfg)         # from the song's VisualizerConfig
# and the host does the rest. The child mode runs host-driven (autonomous=false),
# so the host is the only thing sampling audio.
class_name VisualizerHost
extends Control

signal mode_changed(mode: String)

@export var bus_name: String = "Master"

var _registry: VisualizerRegistry = VisualizerRegistry.new()
var _frame_source: VisualizerFrameSource = VisualizerFrameSource.new()
var _config: VisualizerRuntimeConfig = VisualizerRuntimeConfig.brand_default()
var _active: Visualizer = null
var _ready_done: bool = false

func _ready() -> void:
	ensure_ready()

# Idempotent setup: pin the host behind gameplay + input-transparent, open the
# single audio tap, wire the Conductor beat / calibration signals, and mount the
# default mode if none is up yet. Called from _ready in the live game; a headless
# test (or a scene that builds the host in code) can call it directly so the host
# does not depend on a frame tick to initialise.
func ensure_ready() -> void:
	if _ready_done:
		return
	_ready_done = true
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = -10
	z_as_relative = false
	_frame_source.attach(bus_name)
	var bus := _autoload("SignalBus")
	if bus != null:
		if bus.has_signal("beat") and not bus.beat.is_connected(_on_beat):
			bus.beat.connect(_on_beat)
		if bus.has_signal("calibration_changed") and not bus.calibration_changed.is_connected(_on_calibration_changed):
			bus.calibration_changed.connect(_on_calibration_changed)
	if _active == null:
		_mount(_config.mode)

func _process(delta: float) -> void:
	if _active == null:
		return
	var frame := _frame_source.sample(delta, _song_time_ms())
	_active.render_frame(frame)

# ===========================================================================
# PUBLIC API
# ===========================================================================

# Apply a full per-song runtime config: (re)mounts the mode if it changed and
# pushes the palette/intensity/settings to the active mode.
func set_runtime_config(config: VisualizerRuntimeConfig) -> void:
	if config == null:
		return
	ensure_ready()
	var mode_changed_now := config.mode != _config.mode or _active == null
	_config = config
	if mode_changed_now:
		_mount(_config.mode)
	elif _active != null:
		_active.configure(_config)

# Build the runtime config from a song's artist VisualizerConfig dict + the
# shared player settings, and apply it.
func set_from_song(song_config: Dictionary, player_settings: VisualizerSettings = null) -> void:
	set_runtime_config(VisualizerRuntimeConfig.from_song(song_config, player_settings))

# Switch mode only, keeping the current palette/intensity/settings.
func set_mode(mode: String) -> void:
	ensure_ready()
	_config.mode = VisualizerMode.normalize(mode)
	_mount(_config.mode)

func active_mode() -> String:
	return _active.mode() if _active != null else _config.mode

func active_visualizer() -> Visualizer:
	return _active

func registry() -> VisualizerRegistry:
	return _registry

# Re-read the shared player settings from user:// and re-apply (e.g. after a
# settings screen save).
func reload_settings() -> void:
	_config.settings = VisualizerSettings.load_shared()
	if _active != null:
		_active.configure(_config)

# ===========================================================================
# Internals
# ===========================================================================

func _mount(mode: String) -> void:
	if _active != null:
		_active.queue_free()
		_active = null
	var vis := _registry.create(mode)
	if vis == null:
		return
	vis.autonomous = false   # the host drives the frames; the mode never samples.
	_active = vis
	add_child(vis)
	vis.configure(_config)
	mode_changed.emit(vis.mode())

func _on_beat(_beat_index: int) -> void:
	_frame_source.on_beat()

func _on_calibration_changed(_config_unused) -> void:
	reload_settings()

func _song_time_ms() -> int:
	var cond := _autoload("Conductor")
	if cond != null and cond.has_method("song_time_ms"):
		return int(cond.song_time_ms())
	return 0

# Tree-safe autoload lookup (an out-of-tree host would trip the absolute-path
# error with get_node on "/root/...").
func _autoload(name: String) -> Node:
	if is_inside_tree():
		return get_node_or_null(NodePath("/root/" + name))
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null(NodePath(name))
	return null
