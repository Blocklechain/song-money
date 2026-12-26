# Visualizer — the SHARED BASE every one of the ten reactive modes extends
# (SPEC §7, Phase 5). It is the stable API the two visualizer build-agents
# implement their disjoint mode sets against, so a mode only ever has to:
#
#   1. set `const MODE := VisualizerMode.<X>`
#   2. draw from the shared frame in `_draw()` (read `current_frame()` +
#      `palette()`), OR override `render_frame()` for node-driven modes.
#
# Everything else — the SPEC §7 NON-NEGOTIABLE gameplay constraints — is enforced
# here ONCE so no mode can get them wrong:
#   * Rendered BEHIND gameplay: z_index is forced negative.
#   * Never intercepts input: mouse_filter = IGNORE, so taps pass straight to the
#     lanes — input responsiveness is unaffected.
#   * Never drives timing: a mode only READS the frame the host computed from the
#     authoritative Conductor clock; it never touches the AudioServer or uses its
#     own `delta` for song timing (SPEC §5).
#   * Readability: the base applies the player's `gameplay_dim` opacity ceiling so
#     notes always stay readable over the effect (SPEC §7).
#   * Accessibility: `reduced_effects`, `reduced_motion`, `no_flash`, the effective
#     intensity ceiling and the device `perf_tier` are all exposed as cheap reads
#     every mode is expected to honour (SPEC §7, §3).
#
# DRIVE MODES:
#   * host-driven (default): a VisualizerHost calls `configure()` then
#     `render_frame(frame)` every frame with the SHARED frame.
#   * autonomous: set `autonomous = true` (the Phase-2 bars .tscn does this) and
#     the base self-samples via its own VisualizerFrameSource each `_process`, so
#     a mode scene mounted directly (without a host) still animates.
class_name Visualizer
extends Control

# Each concrete mode declares `const MODE := VisualizerMode.<X>` (the base
# declares none — a child const of the same name would be a parse error). `mode()`
# reads the leaf script's MODE constant, so a mode only has to set that const.

# When true, this node drives itself from its own audio tap each frame (for a
# mode scene mounted directly, e.g. the Phase-2 bars .tscn). When false (the
# default), a VisualizerHost pushes shared frames via render_frame().
@export var autonomous: bool = false
# The bus the autonomous tap samples (ignored when host-driven).
@export var bus_name: String = "Master"
# z_index the effect is pinned behind gameplay at (SPEC §7 "behind gameplay").
@export var behind_z_index: int = -10

var _config: VisualizerRuntimeConfig = VisualizerRuntimeConfig.brand_default()
var _frame: VisualizerFrame = VisualizerFrame.zero()
var _auto_source: VisualizerFrameSource = null
var _configured: bool = false

func _ready() -> void:
	# Enforce the SPEC §7 constraints for EVERY mode, here, once.
	_apply_constraints()
	if not _configured:
		# Mounted without an explicit configure() (e.g. a direct .tscn mount):
		# fall back to the brand default + shared player settings.
		configure(VisualizerRuntimeConfig.brand_default())
	_apply_gameplay_dim()
	# React to the Phase-2 reduced-effects toggle live (SignalBus is tree-safe).
	var bus := get_node_or_null(^"/root/SignalBus")
	if bus != null:
		if bus.has_signal("calibration_changed") and not bus.calibration_changed.is_connected(_on_calibration_changed):
			bus.calibration_changed.connect(_on_calibration_changed)
		if autonomous and bus.has_signal("beat") and not bus.beat.is_connected(_on_beat):
			bus.beat.connect(_on_beat)
	if autonomous:
		_ensure_auto_source()

func _process(delta: float) -> void:
	if not autonomous:
		return
	var src := _ensure_auto_source()
	var t := _song_time_ms()
	render_frame(src.sample(delta, t))

# ===========================================================================
# PUBLIC API (the stable seam the build-agents + the host use)
# ===========================================================================

# Apply a per-song runtime config (artist palette/mode/intensity + player
# accessibility/perf settings). Idempotent; safe to call before or after _ready.
func configure(config: VisualizerRuntimeConfig) -> void:
	if config != null:
		_config = config
	_configured = true
	# Re-assert the SPEC §7 constraints here too, so a mode created + configured
	# before it enters the tree (e.g. by the host, or a headless test) is already
	# behind-gameplay / input-ignored / readability-dimmed without waiting on _ready.
	_apply_constraints()
	_apply_gameplay_dim()
	_on_configured()
	queue_redraw()

# Push ONE shared frame (host-driven path). Stores it and requests a redraw; a
# node-driven mode overrides this to move its nodes instead of (or as well as)
# drawing. The base NEVER interprets `frame.t_ms` as a timer.
func render_frame(frame: VisualizerFrame) -> void:
	if frame != null:
		_frame = frame
	queue_redraw()

# The mode identifier of this instance. Reads the LEAF script's `MODE` constant
# (constants are not polymorphic in GDScript, so the base cannot just `return
# MODE`), which is why a concrete mode only needs to declare `const MODE`.
func mode() -> String:
	var s: Script = get_script()
	if s != null:
		var consts: Dictionary = s.get_script_constant_map()
		if consts.has("MODE"):
			return str(consts["MODE"])
	return "base"

# --- cheap reads every mode uses -------------------------------------------
func current_frame() -> VisualizerFrame:
	return _frame

func palette() -> VisualizerPalette:
	return _config.palette

func settings() -> VisualizerSettings:
	return _config.settings

func config() -> VisualizerRuntimeConfig:
	return _config

func effective_intensity() -> String:
	return _config.effective_intensity()

# A single 0..1-ish amplitude scalar for the effective intensity (post-clamp).
func intensity_scale() -> float:
	return _config.intensity_scale()

# A 0..1 element-budget multiplier (particles/segments) for the device tier.
func detail_scale() -> float:
	return _config.settings.detail_scale()

func is_reduced() -> bool:
	return _config.settings.is_low_power()

func is_motion_reduced() -> bool:
	return _config.settings.reduced_motion

func is_no_flash() -> bool:
	return _config.settings.no_flash

func gameplay_dim() -> float:
	return _config.settings.gameplay_dim

# Every mode supports reduced effects by contract (enforced through this base).
func supports_reduced_effects() -> bool:
	return true

# Clamp an alpha so an effect can never fully obscure the playfield (SPEC §7).
# Modes multiply their fill alpha through this.
func clamp_alpha(alpha: float) -> float:
	return clampf(alpha, 0.0, gameplay_dim())

# ===========================================================================
# Overridable hooks for concrete modes
# ===========================================================================

# Called whenever configure() runs (palette/settings may have changed). A mode
# rebuilds any cached colors / element pools here. Default: nothing.
func _on_configured() -> void:
	pass

# ===========================================================================
# Internals
# ===========================================================================

# Enforce the SPEC §7 non-negotiables (behind gameplay + input-transparent).
# Safe to call out of tree (plain property writes).
func _apply_constraints() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE   # never intercept gameplay taps
	z_index = behind_z_index                     # always behind gameplay
	z_as_relative = false

func _apply_gameplay_dim() -> void:
	# The whole node's opacity is ceilinged so notes read over it. A mode may dip
	# BELOW this with per-element alpha, but never above it.
	modulate.a = clampf(gameplay_dim(), 0.0, 1.0)

func _ensure_auto_source() -> VisualizerFrameSource:
	if _auto_source == null:
		_auto_source = VisualizerFrameSource.new()
		_auto_source.attach(bus_name)
	return _auto_source

func _on_beat(_beat_index: int) -> void:
	if _auto_source != null:
		_auto_source.on_beat()

func _on_calibration_changed(_config) -> void:
	# The Phase-2 single reduced-effects toggle changed: reload the shared player
	# settings and re-apply (keeps modes reactive without a restart).
	var reloaded := VisualizerSettings.load_shared()
	_config.settings = reloaded
	_apply_gameplay_dim()
	_on_configured()
	queue_redraw()

# The authoritative song time for the autonomous path, read from the Conductor
# autoload when present (0 headless / before playback). Tree-safe (an out-of-tree
# node would trip the absolute-path error).
func _song_time_ms() -> int:
	var cond := _autoload("Conductor")
	if cond != null and cond.has_method("song_time_ms"):
		return int(cond.song_time_ms())
	return 0

func _autoload(name: String) -> Node:
	if is_inside_tree():
		return get_node_or_null(NodePath("/root/" + name))
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null(NodePath(name))
	return null
