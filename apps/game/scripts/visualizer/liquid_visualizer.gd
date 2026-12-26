# LiquidVisualizer — mode 7 "liquid" (SPEC §7). Fluid/organic metaball motion: a
# handful of soft blobs orbit on Lissajous paths and swell with the SHARED
# VisualizerFrame (bass/amplitude grow them, the beat gives a pulse). Because a
# fluid field is intrinsically per-pixel, it is rendered by a GPU shader
# (`liquid.gdshader`, SPEC §20 "shaders/GPU over CPU"): this script only computes
# the blob centres/radii from the shared frame and pushes them as uniforms. It is
# a node-driven mode, so it OVERRIDES render_frame() (no CPU _draw) — the base
# still enforces every SPEC §7 gameplay constraint (behind gameplay, input
# ignored, opacity ceilinged to gameplay_dim, which keeps the full-rect fill from
# ever obscuring the notes).
#
# Accessibility/perf (SPEC §7/§3/§20): the blob count is scaled DOWN by
# detail_scale()/reduced-effects; the orbital drift is a MOTION effect frozen
# under reduced_motion; the soft glow rim is a FLASH source disabled under
# no_flash / reduced-effects.
#
# The blob simulation (`blob_count`, `blob_position`, `blob_radius`) is PURE +
# static so the frame→field mapping is unit-tested headless (SPEC §23).
extends Visualizer

const MODE := VisualizerMode.LIQUID
const SHADER_PATH := "res://scripts/visualizer/liquid.gdshader"
const MAX_BLOBS := 12   # must match liquid.gdshader

@export var blobs_full: int = 9
@export var blobs_reduced: int = 4
# Orbit rate in radians / second of song time (a visual envelope, NOT a clock).
@export var drift_speed: float = 0.6

var _rect: ColorRect = null
var _mat: ShaderMaterial = null
var _blobs: int = 9

func _on_configured() -> void:
	_blobs = blob_count(is_reduced(), detail_scale(), blobs_full, blobs_reduced)
	_ensure_visual()
	_push_palette()

func render_frame(frame: VisualizerFrame) -> void:
	# Store the shared frame + request a redraw via the base, then drive the GPU
	# uniforms. The base NEVER interprets frame.t_ms as a timer (SPEC §5): we read
	# it only as a deterministic phase for the orbital drift.
	super.render_frame(frame)
	_ensure_visual()
	if _mat == null:
		return
	var f := current_frame()
	var scale := intensity_scale()
	var phase := 0.0
	if not is_motion_reduced():
		phase = float(f.t_ms) / 1000.0 * drift_speed
	var centers := PackedVector2Array()
	var radii := PackedFloat32Array()
	centers.resize(MAX_BLOBS)
	radii.resize(MAX_BLOBS)
	for i in MAX_BLOBS:
		if i < _blobs:
			centers[i] = blob_position(i, _blobs, phase)
			radii[i] = blob_radius(i, _blobs, f.bass, f.amplitude, f.beat, scale)
		else:
			centers[i] = Vector2(-1.0, -1.0)
			radii[i] = 0.0
	_mat.set_shader_parameter("centers", centers)
	_mat.set_shader_parameter("radii", radii)
	_mat.set_shader_parameter("blob_count", _blobs)
	_mat.set_shader_parameter("intensity", clampf(0.7 + scale * 0.5, 0.4, 2.0))
	# Glow is a soft-bloom/flash term: off under no_flash OR reduced-effects.
	_mat.set_shader_parameter("glow", 0.0 if (is_no_flash() or is_reduced()) else 1.0)

# ===========================================================================
# PURE helpers — headless-tested (no renderer / AudioServer needed, SPEC §23).
# ===========================================================================

static func blob_count(reduced: bool, detail: float, full: int, low: int) -> int:
	if reduced:
		return low
	return clampi(int(round(lerpf(float(low), float(full), clampf(detail, 0.0, 1.0)))), low, MAX_BLOBS)

# Blob centre in 0..1 UV at the given phase. Each blob rides its own Lissajous
# orbit around the centre so the field churns organically; `phase` held at 0
# (reduced_motion) freezes every blob in place. Deterministic.
static func blob_position(index: int, count: int, phase: float) -> Vector2:
	var k := float(index)
	# Decorrelated frequencies + phase offsets per blob.
	var fx := 0.7 + k * 0.13
	var fy := 0.9 + k * 0.17
	var ox := k * 2.399   # ~golden-angle spread
	var oy := k * 1.123
	var x := 0.5 + 0.34 * sin(phase * fx + ox)
	var y := 0.5 + 0.34 * sin(phase * fy + oy + 1.57)
	return Vector2(clampf(x, 0.0, 1.0), clampf(y, 0.0, 1.0))

# Blob radius in UV units. A resting size swells with bass + overall amplitude
# and a short beat pulse, scaled by the effective intensity. Clamped so the field
# never fills the whole screen (readability is also ceilinged by the base node).
static func blob_radius(index: int, count: int, bass: float, amplitude: float,
		beat: float, scale: float) -> float:
	var base := 0.10 + 0.02 * float(index % 3)
	var swell := (bass * 0.6 + amplitude * 0.4) * 0.14 + beat * 0.05
	return clampf((base + swell) * clampf(scale, 0.4, 1.6), 0.04, 0.32)

# ===========================================================================
# Internals
# ===========================================================================

# Lazily build the full-rect ColorRect + ShaderMaterial the GPU field renders on.
# Safe out of tree (headless tests): add_child works, and a missing/!compiling
# shader simply means nothing is drawn — never a crash.
func _ensure_visual() -> void:
	if _rect != null:
		return
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.color = Color(0, 0, 0, 0)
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
