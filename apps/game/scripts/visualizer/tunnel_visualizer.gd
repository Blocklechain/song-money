# TunnelVisualizer — mode 5 "tunnel" (SPEC §7): a forward-moving geometric
# tunnel. A stack of concentric polygon rings recedes to a vanishing point at
# screen centre; each ring's depth advances with the authoritative song time
# (`frame.t_ms`, SPEC §5) so the whole tunnel appears to rush FORWARD toward the
# player, speeding with amplitude and widening on each beat. A per-depth twist
# gives it a helix feel.
#
# Depth is a PURE function of the song time + a per-ring phase (wrapped with
# fmod), so there is no per-frame integration — a restart/seek never produces a
# jump, and running frames headlessly is deterministic (SPEC §23).
#
# SPEC §7 non-negotiables are the base's. Accessibility/perf reads honoured here:
#   * reduced_effects / low-power → far fewer rings + square (4-side) sections +
#     no twist (the cheap fallback).
#   * reduced_motion → the forward rush AND the twist are frozen; rings sit at
#     fixed depths and only their width breathes with the bands (SPEC §3).
#   * no_flash → the bright near-ring highlight is dropped.
extends Visualizer

const MODE := VisualizerMode.TUNNEL

@export var rings_full: int = 18
@export var rings_reduced: int = 6
@export var sides_full: int = 6
@export var sides_reduced: int = 4
@export var radius_fraction: float = 1.15   # >1 so the nearest ring runs off-screen
@export var base_alpha: float = 0.66

var _rings_count: int = 18
# Rebuilt each frame: Array of {points:PackedVector2Array, depth:float}.
var _geo: Array = []

func _on_configured() -> void:
	_rebuild()
	queue_redraw()

func render_frame(frame: VisualizerFrame) -> void:
	super(frame)
	_rebuild()

# Resolved ring count — degrades under reduced effects (tested).
func ring_count() -> int:
	if is_reduced():
		return rings_reduced
	return clampi(int(round(rings_full * detail_scale())), rings_reduced, rings_full)

func side_count() -> int:
	return sides_reduced if is_reduced() else sides_full

# PURE depth ∈[0,1) of ring `k` of `n` at song time `t_ms`, advancing at `speed`
# rings/sec (0 when motion is frozen). 0 == far (vanishing point), →1 == near.
# Renderer-free for headless unit tests (SPEC §23).
static func ring_depth(k: int, n: int, t_ms: int, speed: float) -> float:
	if n <= 0:
		return 0.0
	var base := float(k) / float(n)
	var adv := float(t_ms) / 1000.0 * speed / float(n)
	return fposmod(base + adv, 1.0)

func _rebuild() -> void:
	_rings_count = ring_count()
	_geo.clear()
	var w := size.x
	var h := size.y
	var center := Vector2(w, h) * 0.5
	var max_r := minf(w, h) * 0.5 * radius_fraction
	var sides := side_count()
	var f := current_frame()
	var scale := intensity_scale()
	var speed := 0.0
	var twist := 0.0
	if not is_motion_reduced():
		speed = 1.6 + f.amplitude * 2.5          # forward rush, song-time driven
		twist = float(f.t_ms) / 1000.0 * 0.5
	# Beat widens the tunnel mouth; a readability-safe scalar.
	var width_mul := 1.0 + (0.0 if is_motion_reduced() else f.beat * 0.18 * scale)
	for k in _rings_count:
		var depth := ring_depth(k, _rings_count, f.t_ms, speed)
		var rad := max_r * depth * width_mul
		if rad < 1.0:
			continue
		var rot := twist * (1.0 + depth)
		var pts := PackedVector2Array()
		pts.resize(sides + 1)
		for s in sides:
			var a := float(s) / float(sides) * TAU + rot
			pts[s] = center + Vector2(cos(a), sin(a)) * rad
		pts[sides] = pts[0]
		_geo.append({"points": pts, "depth": depth})

func _draw() -> void:
	if size.x <= 0.0 or size.y <= 0.0 or _geo.is_empty():
		return
	var pal := palette()
	for ring in _geo:
		var pts: PackedVector2Array = ring["points"]
		if pts.size() < 2:
			continue
		var depth: float = ring["depth"]
		# Far rings are dim background colour; near rings brighten to primary.
		var col := pal.background.lerp(pal.primary, clampf(depth, 0.0, 1.0))
		if not is_no_flash() and depth > 0.8:
			col = col.lerp(pal.accent, (depth - 0.8) / 0.2)
		col.a = base_alpha * clampf(depth + 0.15, 0.15, 1.0)
		var width := 1.5 + depth * (2.0 if is_reduced() else 3.5)
		draw_polyline(pts, col, width, true)
