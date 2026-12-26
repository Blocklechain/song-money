# NebulaVisualizer — mode 10 "nebula" (SPEC §7). Atmospheric cosmic clouds: a
# drifting fbm cloud field whose density breathes with the SHARED VisualizerFrame
# (mid/amplitude thicken the clouds, the beat gives a gentle swell), with a few
# treble-driven twinkle stars on top. The cloud field is intrinsically per-pixel,
# so it runs on a GPU shader (`nebula.gdshader`, SPEC §20 "shaders/GPU over CPU");
# this script computes the drift/brightness/octaves from the shared frame and
# pushes them as uniforms, and draws only the cheap twinkle stars in _draw().
#
# It is node-driven, so it overrides render_frame() (and still draws stars in
# _draw()). The base enforces every SPEC §7 gameplay constraint (behind gameplay,
# input ignored, opacity ceilinged to gameplay_dim — so the cloud fill can never
# obscure the notes).
#
# Accessibility/perf (SPEC §7/§3/§20): the fbm `octaves` are lowered on low-power
# devices; the cloud drift is a MOTION effect frozen under reduced_motion; the
# twinkle stars are a FLASH source disabled under no_flash / reduced-effects.
#
# `drift_offset`, `cloud_brightness` and `octave_count` are PURE + static so the
# frame→cloud mapping is unit-tested headless (SPEC §23).
extends Visualizer

const MODE := VisualizerMode.NEBULA
const SHADER_PATH := "res://scripts/visualizer/nebula.gdshader"

@export var octaves_full: int = 5
@export var octaves_reduced: int = 2
@export var stars_full: int = 48
@export var stars_reduced: int = 0
# Cloud drift rate in UV / second of song time (a visual envelope, NOT a clock).
@export var drift_speed: float = 0.03

var _rect: ColorRect = null
var _mat: ShaderMaterial = null
var _octaves: int = 5
var _stars: int = 48

func _on_configured() -> void:
	_octaves = octave_count(is_reduced(), detail_scale(), octaves_full, octaves_reduced)
	_stars = stars_reduced if (is_reduced() or is_no_flash()) else int(round(stars_full * detail_scale()))
	_ensure_visual()
	_push_palette()
	queue_redraw()

func render_frame(frame: VisualizerFrame) -> void:
	super.render_frame(frame)
	_ensure_visual()
	if _mat == null:
		return
	var f := current_frame()
	var scale := intensity_scale()
	var phase := 0.0
	if not is_motion_reduced():
		phase = float(f.t_ms) / 1000.0
	var drift := drift_offset(phase, drift_speed)
	_mat.set_shader_parameter("drift", drift)
	_mat.set_shader_parameter("brightness", cloud_brightness(f.mid, f.amplitude, f.beat, scale))
	_mat.set_shader_parameter("intensity", clampf(0.7 + scale * 0.4, 0.4, 1.8))
	_mat.set_shader_parameter("octaves", _octaves)

func _draw() -> void:
	# Cosmic twinkle: a handful of treble-driven points over the cloud field. This
	# is the only CPU element and it is a FLASH source, so it is disabled under
	# no_flash / reduced-effects (then _stars == 0) and under reduced_motion the
	# twinkle is held steady.
	if _stars <= 0:
		return
	var w := size.x
	var h := size.y
	if w <= 0.0 or h <= 0.0:
		return
	var f := current_frame()
	var pal := palette()
	var scale := intensity_scale()
	var twinkle := 1.0
	if not is_motion_reduced():
		twinkle = 0.6 + 0.4 * sin(float(f.t_ms) / 180.0)
	var brightness := clampf(f.treble * scale * twinkle, 0.0, 1.0)
	if brightness <= 0.02:
		return
	for i in _stars:
		# Deterministic pseudo-random placement (stable across frames).
		var sx := fposmod(sin(float(i) * 12.9898) * 43758.5453, 1.0)
		var sy := fposmod(sin(float(i) * 78.233) * 12543.123, 1.0)
		var r := 1.0 + float(i % 3) * 0.6
		var col := pal.accent.lerp(Color(1, 1, 1, 1), 0.5)
		col.a = brightness * (0.5 + 0.5 * float((i + int(f.t_ms / 200)) % 2))
		draw_circle(Vector2(sx * w, sy * h), r, col)

# ===========================================================================
# PURE helpers — headless-tested (no renderer / AudioServer needed, SPEC §23).
# ===========================================================================

static func octave_count(reduced: bool, detail: float, full: int, low: int) -> int:
	if reduced:
		return low
	return clampi(int(round(lerpf(float(low), float(full), clampf(detail, 0.0, 1.0)))), low, 6)

# The cloud drift offset at the given song-time phase. Held at (0,0) when phase is
# 0 (reduced_motion), so the field is frozen. Deterministic.
static func drift_offset(phase: float, speed: float) -> Vector2:
	return Vector2(phase * speed, phase * speed * 0.6)

# Cloud density/brightness 0..1 from the mid + amplitude energy with a short beat
# swell, scaled by the effective intensity. Monotonic, clamped.
static func cloud_brightness(mid: float, amplitude: float, beat: float, scale: float) -> float:
	var b := (mid * 0.55 + amplitude * 0.45) * scale + beat * 0.12 * scale
	return clampf(0.1 + b * 0.7, 0.0, 1.0)

# ===========================================================================
# Internals
# ===========================================================================

func _ensure_visual() -> void:
	if _rect != null:
		return
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.color = Color(0, 0, 0, 0)
	_rect.z_index = -1   # clouds behind the twinkle stars this node draws
	var shader := load(SHADER_PATH)
	if shader is Shader:
		_mat = ShaderMaterial.new()
		_mat.shader = shader
		_rect.material = _mat
	add_child(_rect)
	_push_palette()

func _push_palette() -> void:
	if _mat == null:
		return
	var pal := palette()
	_mat.set_shader_parameter("col_primary", pal.primary)
	_mat.set_shader_parameter("col_secondary", pal.secondary)
	_mat.set_shader_parameter("col_accent", pal.accent)
	_mat.set_shader_parameter("col_bg", pal.background)
