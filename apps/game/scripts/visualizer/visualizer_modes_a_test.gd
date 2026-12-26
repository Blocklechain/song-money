# visualizer_modes_a_test.gd — the "visualizers-a" mode set (SPEC §7/§23):
# WAVEFORM, RADIAL, PARTICLES, TUNNEL, STARFIELD. Each is a Visualizer impl driven
# ONLY by the shared VisualizerFrame + the per-song VisualizerRuntimeConfig.
#
# Proven headlessly (the honest acceptance gate, SPEC §21/§23):
#   * each mode's script loads + the registry resolves it to its OWN impl (not the
#     bars fallback) — i.e. it parses and extends the base correctly;
#   * each inherits the SPEC §7 non-negotiables from the base (behind gameplay,
#     input-ignored, readability dim) — so it can never block gameplay;
#   * each runs many frames against a fixture spectrum producing only finite
#     geometry (no script errors / NaNs);
#   * each VISIBLY DEGRADES its element budget under reduced-effects;
#   * each mode's pure drive math matches its contract.
# NOT proven here (a human + per-device gate): the subjective visual polish, the
# real-device GPU/thermal cost, and motion/flash comfort.
extends TestBase

const MODES_A := ["waveform", "radial", "particles", "tunnel", "starfield"]
# mode → the public "resolved element budget" read used for the degrade check.
const BUDGET_METHOD := {
	"waveform": "sample_count",
	"radial": "segment_count",
	"particles": "particle_count",
	"tunnel": "ring_count",
	"starfield": "star_count",
}

# A deterministic fixture spectrum — a handful of frames exercising silence, a
# bass-heavy beat hit, a treble sparkle, and a full-amplitude surge.
func _fixture_frames() -> Array:
	return [
		VisualizerFrame.zero(),
		VisualizerFrame.make(0.9, 0.3, 0.1, 0.7, 1.0, 0.8, 250),
		VisualizerFrame.make(0.2, 0.5, 0.95, 0.6, 0.4, 0.3, 500),
		VisualizerFrame.make(1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1000),
		VisualizerFrame.make(0.1, 0.1, 0.1, 0.15, 0.05, 0.0, 1500),
	]

func _make(mode: String, settings: VisualizerSettings = null) -> Visualizer:
	var reg := VisualizerRegistry.new()
	var vis := reg.create(mode)
	var cfg := VisualizerRuntimeConfig.new()
	cfg.intensity = "intense"
	if settings != null:
		cfg.settings = settings
	vis.configure(cfg)
	# Set the size AFTER configure: the base's _apply_constraints() applies a
	# full-rect anchor preset during configure, which (with no parent out of tree)
	# would reset an earlier size. Collapse the anchors first so setting an explicit
	# size does not warn about opposite anchors, then rebuild at this size.
	vis.set_anchors_preset(Control.PRESET_TOP_LEFT)
	vis.size = Vector2(1080, 1920)   # a realistic playfield so geometry is in pixels
	vis.render_frame(VisualizerFrame.zero())
	return vis

# --- every mode resolves to its OWN implementation (parses + extends base) ---
func test_all_modes_a_resolve_to_own_impl() -> void:
	var reg := VisualizerRegistry.new()
	for m in MODES_A:
		assert_true(reg.has_implementation(m), "%s has its own implementation" % m)
		var vis := reg.create(m)
		assert_not_null(vis, "create(%s)" % m)
		assert_true(vis is Visualizer, "%s is a Visualizer" % m)
		assert_eq(vis.mode(), m, "%s resolves to its own impl, not the bars fallback" % m)
		vis.free()

# --- every mode inherits the SPEC §7 non-negotiables from the base ----------
func test_all_modes_a_enforce_gameplay_constraints() -> void:
	for m in MODES_A:
		var vis := _make(m)
		assert_eq(vis.mouse_filter, Control.MOUSE_FILTER_IGNORE, "%s never intercepts taps" % m)
		assert_true(vis.z_index < 0, "%s renders behind gameplay" % m)
		assert_false(vis.z_as_relative, "%s absolute z" % m)
		assert_true(vis.modulate.a <= vis.gameplay_dim() + 0.0001, "%s opacity ceilinged" % m)
		assert_true(vis.supports_reduced_effects(), "%s supports reduced effects" % m)
		vis.free()

# --- every mode runs the fixture spectrum producing only finite geometry -----
func test_all_modes_a_run_frames_without_error() -> void:
	for m in MODES_A:
		var vis := _make(m)
		# Drive the fixture a few times over (≈ plenty of frames), advancing song time.
		for pass_i in 24:
			for base in _fixture_frames():
				var f := VisualizerFrame.make(base.bass, base.mid, base.treble,
					base.amplitude, base.beat, base.transient, base.t_ms + pass_i * 2000)
				vis.render_frame(f)
		assert_true(_geometry_is_finite(vis, m), "%s produced only finite geometry over many frames" % m)
		vis.free()

# Pull each mode's rebuilt geometry and assert every point/particle is finite and
# the field is non-empty at a real size (the per-frame math actually ran).
func _geometry_is_finite(vis: Visualizer, mode: String) -> bool:
	match mode:
		"waveform":
			var pts: PackedVector2Array = vis._points
			if pts.size() < 2:
				return false
			for p in pts:
				if not _finite(p):
					return false
			return true
		"radial":
			var rings: Array = vis._rings
			if rings.is_empty():
				return false
			for ring in rings:
				for p in (ring as PackedVector2Array):
					if not _finite(p):
						return false
			return true
		"particles":
			var ps: Array = vis._draw_particles
			if ps.is_empty():
				return false
			for p in ps:
				if not _finite(p["pos"]) or not is_finite(p["r"]):
					return false
			return true
		"tunnel":
			var geo: Array = vis._geo
			# Depth wrapping can momentarily cull sub-pixel rings, but the stack is
			# never entirely empty at this size/speed.
			if geo.is_empty():
				return false
			for ring in geo:
				for p in (ring["points"] as PackedVector2Array):
					if not _finite(p):
						return false
			return true
		"starfield":
			var stars: Array = vis._stars
			if stars.is_empty():
				return false
			for s in stars:
				if not _finite(s["pos"]) or not _finite(s["prev"]) or not is_finite(s["bright"]):
					return false
			return true
	return false

func _finite(v: Vector2) -> bool:
	return is_finite(v.x) and is_finite(v.y)

# --- every mode VISIBLY degrades its element budget under reduced effects -----
func test_all_modes_a_degrade_under_reduced_effects() -> void:
	for m in MODES_A:
		var high := VisualizerSettings.new()
		high.perf_tier = "high"          # full budget
		var low := VisualizerSettings.new()
		low.reduced_effects = true        # cheap fallback
		var vfull := _make(m, high)
		var vred := _make(m, low)
		var method: String = BUDGET_METHOD[m]
		var full: int = vfull.call(method)
		var reduced: int = vred.call(method)
		assert_true(reduced < full, "%s degrades its element budget under reduced-effects (%d < %d)" % [m, reduced, full])
		assert_true(reduced >= 1, "%s still renders something when reduced (%d)" % [m, reduced])
		vfull.free()
		vred.free()

# --- pure drive math per mode (renderer-free) -------------------------------
func test_waveform_sample_at_edges_and_centre() -> void:
	var WF := load("res://scripts/visualizer/waveform_visualizer.gd")
	# The edge envelope forces the trace to the centre line at both ends.
	assert_almost_eq(WF.sample_at(0.0, 1.0, 1.0, 1.0, 0.3), 0.0, 0.0001, "left edge pinned")
	assert_almost_eq(WF.sample_at(1.0, 1.0, 1.0, 1.0, 0.3), 0.0, 0.0001, "right edge pinned")
	# Silence anywhere → flat line.
	assert_almost_eq(WF.sample_at(0.5, 0.0, 0.0, 0.0, 0.9), 0.0, 0.0001, "silence is flat")
	# Within [-1,1] for full-energy input.
	assert_true(absf(WF.sample_at(0.37, 1.0, 1.0, 1.0, 1.1)) <= 1.0, "bounded displacement")

func test_radial_radius_level_maps_bands_to_angles() -> void:
	var RD := load("res://scripts/visualizer/radial_visualizer.gd")
	# Top of the circle (angle +PI/2, sin=+1) is treble; bottom (-PI/2) is bass.
	assert_almost_eq(RD.radius_level_at(PI * 0.5, 0.0, 0.0, 1.0), 1.0, 0.0001, "top = treble")
	assert_almost_eq(RD.radius_level_at(-PI * 0.5, 1.0, 0.0, 0.0), 1.0, 0.0001, "bottom = bass")
	# Side (angle 0, sin=0) is mid.
	assert_almost_eq(RD.radius_level_at(0.0, 0.0, 1.0, 0.0), 1.0, 0.0001, "side = mid")
	assert_eq(RD.radius_level_at(0.3, 0.0, 0.0, 0.0), 0.0, "silence → 0")

func test_particles_radius_fraction_grows_with_beat() -> void:
	var PT := load("res://scripts/visualizer/particles_visualizer.gd")
	var calm: float = PT.radius_fraction_for(0.5, 0.2, 0.0, 1.0)
	var hit: float = PT.radius_fraction_for(0.5, 0.2, 1.0, 1.0)
	assert_true(hit > calm, "a beat pushes a particle outward (%f > %f)" % [hit, calm])
	assert_true(PT.radius_fraction_for(0.5, 0.2, 5.0, 1.0) <= 1.2, "radius fraction stays clamped")

func test_tunnel_ring_depth_wraps_and_advances() -> void:
	var TN := load("res://scripts/visualizer/tunnel_visualizer.gd")
	# Frozen (speed 0): depth is the static base fraction.
	assert_almost_eq(TN.ring_depth(0, 10, 999999, 0.0), 0.0, 0.0001, "frozen ring stays at base depth")
	assert_almost_eq(TN.ring_depth(5, 10, 999999, 0.0), 0.5, 0.0001)
	# Always within [0,1).
	var d: float = TN.ring_depth(3, 8, 1234, 2.0)
	assert_true(d >= 0.0 and d < 1.0, "depth wraps into [0,1)")

func test_starfield_star_depth_wraps_and_advances() -> void:
	var SF := load("res://scripts/visualizer/starfield_visualizer.gd")
	# Frozen (speed 0): depth is the static phase.
	assert_almost_eq(SF.star_depth(0.3, 777777, 0.0), 0.3, 0.0001, "frozen star holds its phase")
	# Advancing stays within [0,1) and actually moves between times.
	var a: float = SF.star_depth(0.1, 0, 0.5)
	var b: float = SF.star_depth(0.1, 500, 0.5)
	assert_true(a >= 0.0 and a < 1.0 and b >= 0.0 and b < 1.0, "depth wraps into [0,1)")
	assert_ne(a, b, "a streaming star advances with song time")

# --- motion-reduced freezes streaming / rotation (SPEC §3) ------------------
func test_motion_reduced_freezes_time_driven_motion() -> void:
	var s := VisualizerSettings.new()
	s.reduced_motion = true
	# Starfield: with motion reduced, two very different song times give the SAME
	# field (no streaming) — the stars hold position and only twinkle.
	var vis := _make("starfield", s)
	vis.render_frame(VisualizerFrame.make(0.5, 0.5, 0.5, 0.6, 0.3, 0.1, 400))
	var first: Vector2 = (vis._stars[0] as Dictionary)["pos"]
	vis.render_frame(VisualizerFrame.make(0.5, 0.5, 0.5, 0.6, 0.3, 0.1, 9000))
	var later: Vector2 = (vis._stars[0] as Dictionary)["pos"]
	assert_almost_eq(first.distance_to(later), 0.0, 0.5, "motion-reduced starfield does not stream")
	vis.free()
