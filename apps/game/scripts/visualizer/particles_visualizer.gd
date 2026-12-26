# ParticlesVisualizer — mode 4 "particles" (SPEC §7): a beat-reactive particle
# field. A pool of particles orbits the screen centre; the whole field is pushed
# OUTWARD on each beat (the shared `frame.beat` decaying pulse) and the loudest
# band expands its own group, so a strong kick blooms the field and it relaxes
# back as the pulse decays — all synced to the music, never to wall-clock time.
#
# The pool is deterministic: each particle's orbit/size/band is seeded ONCE (per
# configure, so the count can follow the device budget) and its on-screen position
# is a PURE function of the particle seed + the authoritative song time + the
# current beat/amplitude pulse. No per-frame integration, so a restart/seek can
# never make it jump, and running frames headlessly is deterministic (SPEC §23).
#
# SPEC §7 non-negotiables are the base's. Accessibility/perf reads honoured here:
#   * reduced_effects / low-power → a small, capped pool + flat dots (no glow).
#   * reduced_motion → no orbital drift (the field only breathes in/out gently,
#     no sweeping motion, SPEC §3).
#   * no_flash → the additive bright core on each particle is dropped.
#   * perf_tier → detail_scale() scales the pool size (SPEC §20).
extends Visualizer

const MODE := VisualizerMode.PARTICLES

@export var count_full: int = 140
@export var count_reduced: int = 28
@export var radius_fraction: float = 0.92
@export var base_alpha: float = 0.7
@export var seed: int = 0x5A17

# Parallel seed arrays (built once per configure).
var _angle: PackedFloat32Array = PackedFloat32Array()
var _base_r: PackedFloat32Array = PackedFloat32Array()
var _size: PackedFloat32Array = PackedFloat32Array()
var _speed: PackedFloat32Array = PackedFloat32Array()
var _band: PackedInt32Array = PackedInt32Array()
var _count: int = 140
# Rebuilt each frame: {pos:Vector2, r:float, band:int}.
var _draw_particles: Array = []

func _on_configured() -> void:
	_build_pool()
	_rebuild()
	queue_redraw()

func render_frame(frame: VisualizerFrame) -> void:
	super(frame)
	_rebuild()

# Resolved pool size — degrades under reduced effects / low tier (tested).
func particle_count() -> int:
	if is_reduced():
		return count_reduced
	return clampi(int(round(count_full * detail_scale())), count_reduced, count_full)

func _build_pool() -> void:
	_count = particle_count()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	_angle.resize(_count)
	_base_r.resize(_count)
	_size.resize(_count)
	_speed.resize(_count)
	_band.resize(_count)
	for i in _count:
		_angle[i] = rng.randf() * TAU
		_base_r[i] = rng.randf_range(0.12, 1.0)
		_size[i] = rng.randf_range(1.0, 3.0)
		_speed[i] = rng.randf_range(-1.0, 1.0)
		_band[i] = rng.randi_range(0, 2)

# PURE radius fraction of a particle at base fraction `br`, given the current
# band energy for its group, the beat pulse, and the effective intensity scale.
# Renderer-free so the field math is unit-tested headless (SPEC §23).
static func radius_fraction_for(br: float, band_energy: float, beat: float, scale: float) -> float:
	var push := beat * 0.35 + band_energy * 0.25
	return clampf(br * (0.6 + 0.4 * scale) + push * scale, 0.0, 1.2)

func _rebuild() -> void:
	if _count != particle_count():
		_build_pool()
	_draw_particles.clear()
	var w := size.x
	var h := size.y
	var center := Vector2(w, h) * 0.5
	var max_r := minf(w, h) * 0.5 * radius_fraction
	var f := current_frame()
	var scale := intensity_scale()
	var bands := [f.bass, f.mid, f.treble]
	var drift := 0.0
	if not is_motion_reduced():
		drift = float(f.t_ms) / 1000.0   # orbital sweep, song-time driven
	for i in _count:
		var bi: int = _band[i]
		var a: float = _angle[i] + drift * _speed[i] * 0.6
		var rfrac := radius_fraction_for(_base_r[i], bands[bi], f.beat, scale)
		var pos := center + Vector2(cos(a), sin(a)) * (rfrac * max_r)
		var r: float = _size[i] * (0.8 + 0.6 * scale) * (1.0 + f.transient * 1.2)
		_draw_particles.append({"pos": pos, "r": maxf(0.75, r), "band": bi})

func _draw() -> void:
	if size.x <= 0.0 or size.y <= 0.0 or _draw_particles.is_empty():
		return
	var pal := palette()
	var band_colors := [pal.primary, pal.secondary, pal.accent]
	for p in _draw_particles:
		var col: Color = band_colors[p["band"]]
		col.a = base_alpha
		draw_circle(p["pos"], p["r"], col)
		# A bright inner core adds sparkle; dropped under reduced + no-flash.
		if not is_reduced() and not is_no_flash():
			var core := col.lerp(Color.WHITE, 0.5)
			core.a = base_alpha * 0.8
			draw_circle(p["pos"], maxf(0.5, p["r"] * 0.45), core)
