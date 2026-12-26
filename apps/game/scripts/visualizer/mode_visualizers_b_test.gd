# mode_visualizers_b_test.gd — Phase-5 acceptance for the "visualizers-b" mode set
# (SPEC §7/§23): LIQUID (7), PULSEGRID (8), TERRAIN (9), NEBULA (10). These four
# are built on the shared Visualizer framework, so this suite proves — HEADLESSLY,
# what can be proven without a GPU/device — that each one:
#   * loads + instantiates through the registry as its OWN implementation (not the
#     bars fallback);
#   * runs many frames of a fixture spectrum through render_frame() without error
#     (host-driven and node-driven paths);
#   * inherits the SPEC §7 non-negotiables from the base (behind gameplay,
#     input-ignored, opacity ceilinged to gameplay_dim);
#   * DEGRADES under reduced-effects / low-power (fewer cells/layers/blobs/octaves)
#     and freezes motion under reduced_motion;
#   * maps the shared frame → visuals correctly (the pure helper math).
#
# NOT covered here (an explicit human + per-device gate, SPEC §21): the subjective
# "feels polished / visually distinctive" look and real-device GPU/thermal/battery
# cost of the shaders — those require on-device review.
extends TestBase

const MODES_B := ["liquid", "pulsegrid", "terrain", "nebula"]

const Pulsegrid := preload("res://scripts/visualizer/pulsegrid_visualizer.gd")
const Terrain := preload("res://scripts/visualizer/terrain_visualizer.gd")
const Liquid := preload("res://scripts/visualizer/liquid_visualizer.gd")
const Nebula := preload("res://scripts/visualizer/nebula_visualizer.gd")

# A deterministic fixture spectrum: a short sweep of frames with varying band
# energy, a periodic beat pulse, and advancing authoritative song-time, so the
# render path is exercised across the whole 0..1 input range (SPEC §23 "synthesized
# fixtures are fine").
func _fixture_frames(n: int) -> Array:
	var out: Array = []
	for i in n:
		var t := float(i) / float(maxi(1, n - 1))
		var bass := 0.5 + 0.5 * sin(t * TAU * 2.0)
		var mid := 0.5 + 0.5 * sin(t * TAU * 3.0 + 1.0)
		var treble := 0.5 + 0.5 * sin(t * TAU * 5.0 + 2.0)
		var amp := (bass + mid + treble) / 3.0
		var beat := 1.0 if (i % 8 == 0) else maxf(0.0, 1.0 - (i % 8) * 0.25)
		out.append(VisualizerFrame.make(bass, mid, treble, amp, beat, treble * 0.5, i * 16))
	return out

func _reduced_config() -> VisualizerRuntimeConfig:
	var cfg := VisualizerRuntimeConfig.new()
	cfg.settings.reduced_effects = true
	cfg.settings.reduced_motion = true
	cfg.settings.no_flash = true
	cfg.settings.perf_tier = "low"
	return cfg

# ===========================================================================
# Registry: all four are their OWN implementation (not the bars fallback).
# ===========================================================================
func test_all_four_modes_registered_as_own_impl() -> void:
	var reg := VisualizerRegistry.new()
	for m in MODES_B:
		assert_true(reg.has_implementation(m), "%s has its own implementation" % m)
		var vis := reg.create(m)
		assert_not_null(vis, "create(%s) returns a Visualizer" % m)
		assert_eq(vis.mode(), m, "%s resolves to its own mode, not the bars fallback" % m)
		vis.free()

# ===========================================================================
# Each mode runs a fixture spectrum through render_frame without error, both
# default and under reduced-effects, and stays alive + inherits the constraints.
# ===========================================================================
func _drive(vis: Visualizer, cfg: VisualizerRuntimeConfig) -> void:
	vis.configure(cfg)
	# SPEC §7 non-negotiables inherited from the base the moment it is configured.
	assert_eq(vis.mouse_filter, Control.MOUSE_FILTER_IGNORE, "input-transparent")
	assert_true(vis.z_index < 0, "behind gameplay")
	assert_true(vis.modulate.a <= vis.gameplay_dim() + 0.0001, "opacity ceilinged for readability")
	assert_true(vis.supports_reduced_effects(), "supports reduced effects by contract")
	for f in _fixture_frames(90):
		vis.render_frame(f)
	assert_not_null(vis.current_frame(), "still has a frame after the sweep")

func test_liquid_runs_default_and_reduced() -> void:
	var a := Liquid.new()
	_drive(a, VisualizerRuntimeConfig.new())
	a.free()
	var b := Liquid.new()
	_drive(b, _reduced_config())
	b.free()

func test_pulsegrid_runs_default_and_reduced() -> void:
	var a := Pulsegrid.new()
	_drive(a, VisualizerRuntimeConfig.new())
	a.free()
	var b := Pulsegrid.new()
	_drive(b, _reduced_config())
	b.free()

func test_terrain_runs_default_and_reduced() -> void:
	var a := Terrain.new()
	_drive(a, VisualizerRuntimeConfig.new())
	a.free()
	var b := Terrain.new()
	_drive(b, _reduced_config())
	b.free()

func test_nebula_runs_default_and_reduced() -> void:
	var a := Nebula.new()
	_drive(a, VisualizerRuntimeConfig.new())
	a.free()
	var b := Nebula.new()
	_drive(b, _reduced_config())
	b.free()

# ===========================================================================
# Degradation under reduced-effects / low-power (element budget shrinks).
# ===========================================================================
func test_pulsegrid_grid_shrinks_under_reduced() -> void:
	var full := Pulsegrid.grid_dims(false, 1.0, 16, 9, 8, 5)
	var low := Pulsegrid.grid_dims(true, 1.0, 16, 9, 8, 5)
	assert_eq(low, Vector2(8, 5), "reduced → the floor lattice")
	assert_true(full.x * full.y > low.x * low.y, "reduced grid has fewer cells")
	# The device detail budget also trims (medium tier < high tier).
	var med := Pulsegrid.grid_dims(false, 0.7, 16, 9, 8, 5)
	assert_true(med.x <= full.x, "medium detail trims columns")

func test_terrain_layers_shrink_under_reduced() -> void:
	assert_eq(Terrain.layer_count(true, 1.0, 5, 2), 2, "reduced → fewest layers")
	assert_true(Terrain.layer_count(false, 1.0, 5, 2) > Terrain.layer_count(true, 1.0, 5, 2), "fewer layers reduced")
	assert_true(Terrain.sample_count(false, 1.0, 64, 20) > Terrain.sample_count(true, 1.0, 64, 20), "fewer samples reduced")

func test_liquid_blobs_shrink_under_reduced() -> void:
	assert_eq(Liquid.blob_count(true, 1.0, 9, 4), 4, "reduced → fewest blobs")
	assert_true(Liquid.blob_count(false, 1.0, 9, 4) > Liquid.blob_count(true, 1.0, 9, 4), "fewer blobs reduced")
	assert_true(Liquid.blob_count(false, 1.0, 20, 4) <= Liquid.MAX_BLOBS, "never exceeds the shader array bound")

func test_nebula_octaves_shrink_under_reduced() -> void:
	assert_eq(Nebula.octave_count(true, 1.0, 5, 2), 2, "reduced → fewest octaves")
	assert_true(Nebula.octave_count(false, 1.0, 5, 2) > Nebula.octave_count(true, 1.0, 5, 2), "fewer octaves reduced")
	assert_true(Nebula.octave_count(false, 1.0, 9, 2) <= 6, "never exceeds the shader loop bound")

# ===========================================================================
# Frame → visual mapping (pure math): silence rests, energy brightens, motion
# freezes under reduced_motion (phase held at 0).
# ===========================================================================
func test_pulsegrid_cell_level_responds_to_energy_and_is_bounded() -> void:
	# Silence → the bottom row is near-dark (only the tiny amplitude floor).
	var quiet := Pulsegrid.cell_level(8, 0, 9, 16, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, false)
	assert_almost_eq(quiet, 0.0, 0.001, "silence rests dark")
	# Full bass lights the bottom-LEFT cell strongly (bass drives the left columns).
	var loud := Pulsegrid.cell_level(8, 0, 9, 16, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, false)
	assert_true(loud > quiet, "bass lights the bottom-left cell")
	assert_true(loud <= 1.0 and loud >= 0.0, "brightness is bounded 0..1")
	# The beat ripple only contributes with motion enabled.
	var no_motion := Pulsegrid.cell_level(4, 8, 9, 16, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 1.0, false)
	var with_motion := Pulsegrid.cell_level(4, 8, 9, 16, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 1.0, true)
	assert_true(with_motion >= no_motion, "the beat ripple is a motion-only add")

func test_terrain_ridge_height_bounded_and_energy_driven() -> void:
	var lo := Terrain.ridge_height(0.3, 0, 5, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0)
	var hi := Terrain.ridge_height(0.3, 0, 5, 0.0, 1.0, 0.5, 1.0, 1.0, 0.0, 1.0)
	assert_true(lo >= 0.0 and lo <= 1.0, "bounded 0..1")
	assert_true(hi >= 0.0 and hi <= 1.0, "bounded 0..1")
	assert_true(hi > lo, "band energy raises the silhouette")
	# Deterministic (no RNG) — identical inputs give an identical height.
	assert_almost_eq(
		Terrain.ridge_height(0.42, 2, 5, 1.3, 0.4, 0.6, 0.2, 0.5, 0.3, 1.0),
		Terrain.ridge_height(0.42, 2, 5, 1.3, 0.4, 0.6, 0.2, 0.5, 0.3, 1.0),
		0.0, "procedural height is deterministic")

func test_liquid_blob_motion_freezes_when_phase_zero() -> void:
	# Two different "times": with motion (distinct phases) the blob moves; with
	# reduced_motion the phase is pinned to 0, so the position is identical.
	var p0 := Liquid.blob_position(3, 9, 0.0)
	var p0_again := Liquid.blob_position(3, 9, 0.0)
	var p1 := Liquid.blob_position(3, 9, 2.0)
	assert_eq(p0, p0_again, "phase 0 (reduced_motion) → frozen position")
	assert_ne(p0, p1, "advancing phase moves the blob")
	# Radius swells with bass/amplitude/beat, bounded so the field never fills.
	var small := Liquid.blob_radius(0, 9, 0.0, 0.0, 0.0, 1.0)
	var big := Liquid.blob_radius(0, 9, 1.0, 1.0, 1.0, 1.0)
	assert_true(big > small, "energy swells the blob")
	assert_true(big <= 0.32, "radius is bounded for readability")

func test_nebula_drift_freezes_and_brightness_tracks_energy() -> void:
	assert_eq(Nebula.drift_offset(0.0, 0.03), Vector2.ZERO, "phase 0 (reduced_motion) → frozen clouds")
	assert_ne(Nebula.drift_offset(5.0, 0.03), Vector2.ZERO, "advancing phase drifts the clouds")
	var quiet := Nebula.cloud_brightness(0.0, 0.0, 0.0, 1.0)
	var loud := Nebula.cloud_brightness(1.0, 1.0, 1.0, 1.0)
	assert_true(loud > quiet, "mid/amplitude thicken the clouds")
	assert_true(loud <= 1.0 and quiet >= 0.0, "bounded 0..1")

# ===========================================================================
# Host integration: the host drives each of the four end-to-end (shared frame,
# behind gameplay) without error.
# ===========================================================================
func test_host_drives_each_mode_b_without_error() -> void:
	for m in MODES_B:
		var host := VisualizerHost.new()
		host.ensure_ready()
		host.set_mode(m)
		assert_eq(host.active_mode(), m, "host mounts %s as its own impl" % m)
		assert_true(host.active_visualizer().z_index < 0, "mounted %s is behind gameplay" % m)
		for i in 60:
			host._process(0.016)
		assert_not_null(host.active_visualizer(), "%s still alive after 60 host frames" % m)
		host.free()
