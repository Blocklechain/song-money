# RadialVisualizer — mode 3 "radial" (SPEC §7): circular frequency geometry.
#
# One-to-three concentric rings around screen centre whose radius is modulated,
# per angle, by the three band energies: the lower hemisphere of the circle is
# driven by bass, the sides by mid, the top by treble, so the ring breathes into
# a distinctive lobed shape that reads as "the song, in the round". The whole
# figure rotates slowly with the authoritative song time (`frame.t_ms`, SPEC §5).
#
# SPEC §7 non-negotiables (behind gameplay, input-ignored, readability dim) are
# the base's. This file honours the accessibility/perf reads:
#   * reduced_effects / low-power → a single ring, far fewer segments, no accent
#     peak pass (the cheap fallback).
#   * reduced_motion → the rotation is frozen (SPEC §3); the rings still pulse
#     with the bands but nothing spins.
#   * no_flash → the bright accent-on-peak pass is skipped.
extends Visualizer

const MODE := VisualizerMode.RADIAL

@export var segments_full: int = 128
@export var segments_reduced: int = 40
@export var rings_full: int = 3
# Outer radius as a fraction of min(screen w,h)/2 that the biggest ring reaches.
@export var radius_fraction: float = 0.86
@export var base_alpha: float = 0.72

var _count: int = 128
# One PackedVector2Array of ring points per ring (rebuilt each frame).
var _rings: Array = []

func _on_configured() -> void:
	_count = _resolve_count()
	_rebuild()
	queue_redraw()

func render_frame(frame: VisualizerFrame) -> void:
	super(frame)
	_rebuild()

# Resolved segment budget per ring — degrades under reduced effects (tested).
func segment_count() -> int:
	return _resolve_count()

# Resolved ring count — one under reduced effects, else the full stack.
func ring_count() -> int:
	return 1 if is_reduced() else rings_full

func _resolve_count() -> int:
	if is_reduced():
		return segments_reduced
	return clampi(int(round(segments_full * detail_scale())), segments_reduced, segments_full)

# PURE per-angle radius weight ∈[0,1] from the three bands: bass weights the
# bottom of the circle, treble the top, mid the sides. `angle` in radians (0 =
# +x, measured CCW). Static + renderer-free for headless unit tests (SPEC §23).
static func radius_level_at(angle: float, bass: float, mid: float, treble: float) -> float:
	var s := sin(angle)               # +1 at top, -1 at bottom
	var wt := clampf(s, 0.0, 1.0)      # top → treble
	var wb := clampf(-s, 0.0, 1.0)     # bottom → bass
	var wm := clampf(1.0 - absf(s), 0.0, 1.0)  # sides → mid
	var sum := wt + wb + wm
	if sum <= 0.0:
		return 0.0
	return (treble * wt + bass * wb + mid * wm) / sum

func _rebuild() -> void:
	_count = _resolve_count()
	var rings := ring_count()
	_rings.resize(rings)
	var w := size.x
	var h := size.y
	var center := Vector2(w, h) * 0.5
	var max_r := minf(w, h) * 0.5 * radius_fraction
	var f := current_frame()
	var scale := intensity_scale()
	var spin := 0.0
	if not is_motion_reduced():
		spin = float(f.t_ms) / 1000.0 * 0.4   # slow rotation, song-time driven
	for r in rings:
		var pts := PackedVector2Array()
		pts.resize(_count + 1)
		# Inner rings are smaller and lag the band response slightly for depth.
		var ring_frac := 1.0 - float(r) * (0.26 if rings > 1 else 0.0)
		var ring_spin := spin * (1.0 if r % 2 == 0 else -0.7)
		for i in _count:
			var a := float(i) / float(_count) * TAU
			var lvl := radius_level_at(a + ring_spin, f.bass, f.mid, f.treble)
			var rad := max_r * ring_frac * (0.35 + 0.65 * clampf(lvl * scale, 0.0, 1.0))
			pts[i] = center + Vector2(cos(a), sin(a)) * rad
		pts[_count] = pts[0]   # close the loop
		_rings[r] = pts

func _draw() -> void:
	if size.x <= 0.0 or size.y <= 0.0 or _rings.is_empty():
		return
	var pal := palette()
	var f := current_frame()
	var width := 2.0 if is_reduced() else 3.0
	for r in _rings.size():
		var pts: PackedVector2Array = _rings[r]
		if pts.size() < 2:
			continue
		var t := 0.0 if _rings.size() == 1 else float(r) / float(_rings.size() - 1)
		var col := pal.primary.lerp(pal.secondary, t)
		# Peaks tip toward the accent; a bright pass, so gated by no_flash (SPEC §3).
		if not is_no_flash():
			col = col.lerp(pal.accent, clampf(f.amplitude + f.beat * 0.4, 0.0, 1.0) * 0.6)
		col.a = base_alpha * (1.0 - t * 0.35)
		draw_polyline(pts, col, width, true)
