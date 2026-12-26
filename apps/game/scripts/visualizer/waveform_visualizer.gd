# WaveformVisualizer — mode 2 "waveform" (SPEC §7): a flowing oscilloscope.
#
# A horizontal trace across the mid-screen whose vertical displacement is the sum
# of three band-driven sine components (bass = slow swell, mid = body, treble =
# fast ripple) with an edge envelope so the line settles to the centre at the
# screen edges. The trace SCROLLS laterally with the authoritative song time
# (`frame.t_ms`, SPEC §5 — never a frame timer), so a dropped frame cannot desync
# the visuals from the music.
#
# Built purely on the shared Visualizer base: the SPEC §7 non-negotiables (behind
# gameplay, input-ignored, readability dim) are the base's; this file only decides
# how the waveform looks and honours the accessibility/perf reads:
#   * reduced_effects / low-power → far fewer sample points + no echo/glow pass.
#   * reduced_motion → the lateral scroll + beat swell are suppressed (the trace
#     still reacts to the bands in place, but nothing sweeps the screen, SPEC §3).
#   * no_flash → the brighter additive echo pass is skipped (no full-screen glow).
#
# The geometry is rebuilt in render_frame() (host-driven, from the shared frame)
# so running frames headlessly exercises the real per-frame math; _draw() only
# emits the precomputed polyline (the on-device look is a human gate, SPEC §23).
extends Visualizer

const MODE := VisualizerMode.WAVEFORM

@export var points_full: int = 256
@export var points_reduced: int = 64
# Fraction of the screen height the loudest sample may travel from the centre.
@export var travel_fraction: float = 0.18
@export var base_alpha: float = 0.8

var _points: PackedVector2Array = PackedVector2Array()
var _echo: PackedVector2Array = PackedVector2Array()
var _count: int = 256

func _on_configured() -> void:
	_count = _resolve_count()
	_rebuild()
	queue_redraw()

# Host-driven: store the shared frame (base) then recompute the trace from it.
func render_frame(frame: VisualizerFrame) -> void:
	super(frame)
	_rebuild()

# The resolved sample-point budget: trimmed hard under reduced-effects/low-power,
# otherwise scaled by the device perf tier (SPEC §20). PURE read — the headless
# test asserts it degrades under reduced effects.
func sample_count() -> int:
	return _resolve_count()

func _resolve_count() -> int:
	if is_reduced():
		return points_reduced
	return clampi(int(round(points_full * detail_scale())), points_reduced, points_full)

# PURE displacement of the trace at a horizontal position x∈[0,1] from the three
# band energies + a running phase. Static + renderer-free so it is unit-tested
# headlessly (SPEC §23). Range is roughly [-1,1] after the /3 normalise.
static func sample_at(x: float, bass: float, mid: float, treble: float, phase: float) -> float:
	var env := sin(clampf(x, 0.0, 1.0) * PI)   # 0 at both edges, 1 at centre
	var w := bass * sin(x * 3.0 * TAU + phase) \
		+ mid * sin(x * 7.0 * TAU - phase * 1.3) \
		+ treble * sin(x * 13.0 * TAU + phase * 0.7)
	return (w / 3.0) * env

func _rebuild() -> void:
	_count = _resolve_count()
	_points.resize(_count)
	var w := size.x
	var h := size.y
	var cy := h * 0.5
	var f := current_frame()
	var scale := intensity_scale()
	var travel := h * travel_fraction * scale
	var phase := 0.0
	if not is_motion_reduced():
		phase = float(f.t_ms) / 1000.0 * 1.2        # lateral scroll (song-time driven)
		travel *= (1.0 + f.beat * 0.4)               # beat swell is a motion effect
	for i in _count:
		var x_norm := float(i) / float(maxi(1, _count - 1))
		var y := cy + sample_at(x_norm, f.bass, f.mid, f.treble, phase) * travel
		_points[i] = Vector2(x_norm * w, y)
	# A faint, slightly offset echo gives the trace depth. It is an extra bright
	# pass, so it is dropped under reduced-effects AND under no-flash (SPEC §7/§3).
	if not is_reduced() and not is_no_flash():
		_echo.resize(_count)
		var off := h * 0.012 * scale
		for i in _count:
			_echo[i] = _points[i] + Vector2(0.0, off)
	else:
		_echo.resize(0)

func _draw() -> void:
	if size.x <= 0.0 or size.y <= 0.0 or _points.size() < 2:
		return
	var pal := palette()
	var width := 2.0 if is_reduced() else 3.0
	if _echo.size() >= 2:
		var ec := pal.secondary
		ec.a = base_alpha * 0.4
		draw_polyline(_echo, ec, width, true)
	var col := pal.primary.lerp(pal.accent, clampf(current_frame().amplitude, 0.0, 1.0))
	col.a = base_alpha
	draw_polyline(_points, col, width, true)
