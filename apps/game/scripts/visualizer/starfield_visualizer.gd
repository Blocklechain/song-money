# StarfieldVisualizer — mode 6 "starfield" (SPEC §7): a reactive cosmic
# environment. A field of stars streams outward from screen centre toward the
# player; the stream SPEEDS with amplitude and surges on each beat, so the field
# "warps" with the music and eases back as the pulse decays. Each star draws a
# short motion streak when it is moving fast.
#
# Each star's depth is a PURE function of its seed + the authoritative song time
# (`frame.t_ms`, SPEC §5) wrapped with fmod, so there is no per-frame integration
# (no restart/seek jump) and running frames headlessly is deterministic (SPEC §23).
# The pool is seeded ONCE per configure so its size can follow the device budget.
#
# SPEC §7 non-negotiables are the base's. Accessibility/perf reads honoured here:
#   * reduced_effects / low-power → a small, capped pool + flat dots (no streaks).
#   * reduced_motion → the stars do NOT stream; they hold position and only
#     twinkle in brightness with the amplitude (no sweeping motion, SPEC §3).
#   * no_flash → per-star brightness is capped and the bright streak is dropped.
#   * perf_tier → detail_scale() scales the pool size (SPEC §20).
extends Visualizer

const MODE := VisualizerMode.STARFIELD

@export var count_full: int = 160
@export var count_reduced: int = 40
@export var radius_fraction: float = 1.1
@export var base_alpha: float = 0.85
@export var seed: int = 0x57A2

# Parallel seed arrays (built once per configure).
var _angle: PackedFloat32Array = PackedFloat32Array()
var _phase: PackedFloat32Array = PackedFloat32Array()   # depth offset 0..1
var _twinkle: PackedFloat32Array = PackedFloat32Array()
var _count: int = 160
# Rebuilt each frame: {pos, prev, r, bright}.
var _stars: Array = []

func _on_configured() -> void:
	_build_pool()
	_rebuild()
	queue_redraw()

func render_frame(frame: VisualizerFrame) -> void:
	super(frame)
	_rebuild()

# Resolved pool size — degrades under reduced effects / low tier (tested).
func star_count() -> int:
	if is_reduced():
		return count_reduced
	return clampi(int(round(count_full * detail_scale())), count_reduced, count_full)

func _build_pool() -> void:
	_count = star_count()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	_angle.resize(_count)
	_phase.resize(_count)
	_twinkle.resize(_count)
	for i in _count:
		_angle[i] = rng.randf() * TAU
		_phase[i] = rng.randf()
		_twinkle[i] = rng.randf() * TAU

# PURE depth ∈[0,1) of a star with offset `phase` at song time `t_ms`, streaming
# at `speed` cycles/sec (0 when motion is frozen). 0 == far (centre, faint),
# →1 == near (edge, bright). Renderer-free for headless unit tests (SPEC §23).
static func star_depth(phase: float, t_ms: int, speed: float) -> float:
	return fposmod(phase + float(t_ms) / 1000.0 * speed, 1.0)

func _rebuild() -> void:
	if _count != star_count():
		_build_pool()
	_stars.clear()
	var w := size.x
	var h := size.y
	var center := Vector2(w, h) * 0.5
	var max_r := minf(w, h) * 0.5 * radius_fraction
	var f := current_frame()
	var scale := intensity_scale()
	var moving := not is_motion_reduced()
	var speed := 0.0
	if moving:
		speed = 0.08 + (f.amplitude * 0.5 + f.beat * 0.4) * scale   # warp speed
	for i in _count:
		var depth := star_depth(_phase[i], f.t_ms, speed) if moving else _phase[i]
		var dir := Vector2(cos(_angle[i]), sin(_angle[i]))
		var pos := center + dir * (depth * max_r)
		# A streak back toward the centre when streaming fast (not when frozen).
		var streak := depth * 0.08 * max_r * (f.amplitude + f.beat) if moving else 0.0
		var prev := center + dir * clampf(depth * max_r - streak, 0.0, max_r)
		var r := (0.6 + depth * 2.2) * (0.8 + 0.4 * scale)
		# Brightness twinkles with depth + amplitude; a stable 0..1 (no flash).
		var bright := clampf(0.3 + depth * 0.7 + f.amplitude * 0.2, 0.0, 1.0)
		if is_no_flash():
			bright = minf(bright, 0.7)
		_stars.append({"pos": pos, "prev": prev, "r": maxf(0.6, r), "bright": bright})

func _draw() -> void:
	if size.x <= 0.0 or size.y <= 0.0 or _stars.is_empty():
		return
	var pal := palette()
	var draw_streaks := not is_reduced() and not is_no_flash() and not is_motion_reduced()
	for s in _stars:
		var col := pal.secondary.lerp(pal.primary, s["bright"])
		col.a = base_alpha * s["bright"]
		if draw_streaks and s["prev"].distance_to(s["pos"]) > 1.0:
			var sc := col
			sc.a = col.a * 0.5
			draw_line(s["prev"], s["pos"], sc, maxf(1.0, s["r"] * 0.6), true)
		draw_circle(s["pos"], s["r"], col)
