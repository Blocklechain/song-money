# visualizer_framework_test.gd — the shared Phase-5 visualizer framework API
# (SPEC §7/§23). Covers the stable seam the two visualizer build-agents implement
# against: the mode enum + registry/factory, the shared audio-input frame, the
# accessibility/perf settings + effective-intensity clamp, the runtime config,
# and the base Visualizer's enforcement of the SPEC §7 gameplay constraints
# (behind gameplay, input-ignored, readability dim, reduced effects). The live
# per-device VISUAL polish is a separate on-device gate.
extends TestBase

# --- mode enum -------------------------------------------------------------
func test_mode_enum_ten_modes_in_order() -> void:
	assert_eq(VisualizerMode.ALL.size(), 10, "ten modes")
	assert_eq(VisualizerMode.ALL[0], "bars", "bars is first / default")
	assert_eq(VisualizerMode.DEFAULT, "bars")
	assert_eq(VisualizerMode.ALL, ["bars", "waveform", "radial", "particles", "tunnel", "starfield", "liquid", "pulsegrid", "terrain", "nebula"])

func test_mode_validation_and_normalize() -> void:
	assert_true(VisualizerMode.is_valid("nebula"))
	assert_false(VisualizerMode.is_valid("disco"))
	assert_eq(VisualizerMode.normalize("disco"), "bars", "unknown → default")
	assert_eq(VisualizerMode.normalize("tunnel"), "tunnel")

# --- shared audio-input frame ----------------------------------------------
func test_frame_zero_is_silence() -> void:
	var f := VisualizerFrame.zero()
	assert_eq(f.bass, 0.0)
	assert_eq(f.amplitude, 0.0)
	assert_eq(f.beat, 0.0)
	assert_eq(f.t_ms, 0)

func test_frame_make_clamps_and_roundtrips() -> void:
	var f := VisualizerFrame.make(2.0, -1.0, 0.5, 0.9, 1.5, 0.3, 1234)
	assert_eq(f.bass, 1.0, "clamped up")
	assert_eq(f.mid, 0.0, "clamped down")
	assert_eq(f.treble, 0.5)
	assert_eq(f.beat, 1.0, "clamped up")
	assert_eq(f.t_ms, 1234)
	var f2 := VisualizerFrame.from_dict(f.to_dict())
	assert_almost_eq(f2.treble, 0.5, 0.0001)
	assert_eq(f2.t_ms, 1234)
	assert_almost_eq(f.energy("bass"), 1.0, 0.0001)
	assert_almost_eq(f.energy("whatever"), f.amplitude, 0.0001)

# --- frame source pure math ------------------------------------------------
func test_frame_source_decay_and_transient() -> void:
	# Beat pulse decays toward 0 and never goes negative.
	assert_almost_eq(VisualizerFrameSource.decay(1.0, 0.1, 3.0), 0.7, 0.0001)
	assert_eq(VisualizerFrameSource.decay(0.1, 1.0, 3.0), 0.0, "floored at 0")
	# A rise in amplitude yields a positive onset; a fall yields 0.
	assert_true(VisualizerFrameSource.transient_from(0.2, 0.5) > 0.0, "rise → onset")
	assert_eq(VisualizerFrameSource.transient_from(0.5, 0.2), 0.0, "fall → 0")
	assert_eq(VisualizerFrameSource.transient_from(0.5, 0.5), 0.0, "flat → 0")

func test_frame_source_rests_without_audio() -> void:
	# Not attached (headless, no tap) → a rest frame, deterministic.
	var src := VisualizerFrameSource.new()
	var f := src.sample(0.016, 500)
	assert_eq(f.bass, 0.0)
	assert_eq(f.amplitude, 0.0)
	assert_eq(f.t_ms, 500, "carries the authoritative song time it was given")
	# A poked beat shows up then decays over subsequent frames.
	src.on_beat()
	var f2 := src.sample(0.0, 600)
	assert_true(f2.beat > 0.0, "beat pulse present after on_beat")

# --- accessibility / perf settings + effective-intensity clamp -------------
func test_settings_effective_intensity_clamps_down_never_up() -> void:
	var s := VisualizerSettings.new()
	# Default ceiling is intense: the artist choice passes through.
	assert_eq(s.effective_intensity("intense"), "intense")
	assert_eq(s.effective_intensity("subtle"), "subtle", "never raised above the artist choice")
	# A player ceiling of standard clamps an intense song DOWN to standard.
	s.max_intensity = "standard"
	assert_eq(s.effective_intensity("intense"), "standard")
	assert_eq(s.effective_intensity("subtle"), "subtle")
	# reduced_effects forces the lowest preset regardless of the artist choice.
	s.reduced_effects = true
	assert_eq(s.effective_intensity("intense"), "subtle", "reduced_effects → lowest")

func test_settings_low_power_and_detail_scale() -> void:
	var s := VisualizerSettings.new()
	assert_false(s.is_low_power(), "defaults are not low-power")
	s.perf_tier = "low"
	assert_true(s.is_low_power(), "low tier is low-power even without reduced_effects")
	assert_true(s.detail_scale() <= 0.4, "low tier trims element budget")
	var s2 := VisualizerSettings.new()
	s2.reduced_effects = true
	assert_true(s2.detail_scale() <= 0.35, "reduced_effects trims hardest")
	assert_true(s2.intensity_scale("intense") <= 0.7, "low-power caps the amplitude scalar")

func test_settings_clamp_values() -> void:
	var s := VisualizerSettings.new()
	s.gameplay_dim = 5.0
	s.max_intensity = "bogus"
	s.perf_tier = "ultra"
	s.clamp_values()
	assert_eq(s.gameplay_dim, 1.0)
	assert_eq(s.max_intensity, "intense")
	assert_eq(s.perf_tier, "medium")

func test_settings_persist_roundtrip() -> void:
	var s := VisualizerSettings.new()
	s.reduced_motion = true
	s.no_flash = true
	s.max_intensity = "standard"
	s.gameplay_dim = 0.4
	s.perf_tier = "high"
	assert_true(s.save_shared(), "persisted to user://")
	var loaded := VisualizerSettings.load_shared()
	assert_true(loaded.reduced_motion)
	assert_true(loaded.no_flash)
	assert_eq(loaded.max_intensity, "standard")
	assert_almost_eq(loaded.gameplay_dim, 0.4, 0.0001)
	assert_eq(loaded.perf_tier, "high")
	# Clean up so the file does not bleed into other suites.
	DirAccess.remove_absolute(ProjectSettings.globalize_path(VisualizerSettings.SAVE_PATH))

# --- runtime config --------------------------------------------------------
func test_runtime_config_from_song() -> void:
	var player := VisualizerSettings.new()
	player.max_intensity = "standard"
	var cfg := VisualizerRuntimeConfig.from_song({
		"mode": "tunnel", "intensity": "intense",
		"palette": {"primary": "#112233", "secondary": "#445566", "accent": "#778899", "background": "#000000"},
	}, player)
	assert_eq(cfg.mode, "tunnel")
	assert_eq(cfg.intensity, "intense", "stores the artist choice")
	assert_eq(cfg.effective_intensity(), "standard", "clamped by the player ceiling")
	assert_eq(cfg.palette.primary, Color("112233"))

func test_runtime_config_defaults_on_bad_input() -> void:
	var cfg := VisualizerRuntimeConfig.from_song({"mode": "disco", "intensity": "turbo"}, VisualizerSettings.new())
	assert_eq(cfg.mode, "bars", "unknown mode → default")
	assert_eq(cfg.intensity, "standard", "unknown intensity → default")

# --- registry / factory ----------------------------------------------------
func test_registry_lists_ten_modes_bars_implemented() -> void:
	var reg := VisualizerRegistry.new()
	assert_eq(reg.modes().size(), 10)
	assert_true(reg.has_implementation("bars"), "bars (the reference impl) is implemented")

func test_registry_creates_every_mode_with_fallback() -> void:
	var reg := VisualizerRegistry.new()
	for m in VisualizerMode.ALL:
		var vis := reg.create(m)
		assert_not_null(vis, "create(%s) returns a Visualizer (own impl or bars fallback)" % m)
		assert_true(vis is Visualizer, "is a Visualizer")
		# Unimplemented modes fall back to the default reference impl.
		if not reg.has_implementation(m):
			assert_eq(vis.mode(), "bars", "unimplemented %s falls back to bars" % m)
		vis.free()

func test_registry_unknown_mode_falls_back() -> void:
	var reg := VisualizerRegistry.new()
	var vis := reg.create("not-a-mode")
	assert_not_null(vis)
	assert_eq(vis.mode(), "bars")
	vis.free()

# --- base Visualizer enforces the SPEC §7 constraints ----------------------
func test_base_configure_applies_palette_and_settings() -> void:
	var vis := Visualizer.new()
	var cfg := VisualizerRuntimeConfig.new()
	cfg.palette = VisualizerPalette.from_dict({"primary": "#abcdef"})
	cfg.intensity = "intense"
	cfg.settings.reduced_effects = true
	vis.configure(cfg)
	assert_eq(vis.palette().primary, Color("abcdef"))
	assert_true(vis.is_reduced(), "reduced settings exposed")
	assert_eq(vis.effective_intensity(), "subtle", "reduced_effects clamps intensity")
	assert_true(vis.supports_reduced_effects())
	vis.free()

func test_base_render_frame_stores_shared_frame() -> void:
	var vis := Visualizer.new()
	vis.render_frame(VisualizerFrame.make(0.3, 0.4, 0.5, 0.6, 0.2, 0.1, 777))
	assert_almost_eq(vis.current_frame().mid, 0.4, 0.0001)
	assert_eq(vis.current_frame().t_ms, 777, "mode reads song time from the frame, never a timer")
	vis.free()

func test_base_clamp_alpha_never_exceeds_gameplay_dim() -> void:
	var vis := Visualizer.new()
	var cfg := VisualizerRuntimeConfig.new()
	cfg.settings.gameplay_dim = 0.5
	vis.configure(cfg)
	assert_almost_eq(vis.clamp_alpha(1.0), 0.5, 0.0001, "alpha ceilinged for readability")
	assert_almost_eq(vis.clamp_alpha(0.2), 0.2, 0.0001)
	vis.free()

func test_base_enforces_behind_and_input_ignore() -> void:
	# The SPEC §7 non-negotiables are enforced by configure() (and again by _ready),
	# so a mode is behind-gameplay / input-transparent the moment it is configured —
	# without waiting on a frame tick.
	var vis := Visualizer.new()
	vis.configure(VisualizerRuntimeConfig.new())
	assert_eq(vis.mouse_filter, Control.MOUSE_FILTER_IGNORE, "never intercepts taps")
	assert_true(vis.z_index < 0, "rendered behind gameplay")
	assert_false(vis.z_as_relative)
	assert_true(vis.modulate.a <= vis.gameplay_dim() + 0.0001, "opacity ceilinged for readability")
	vis.free()

# --- bars reference impl: pure band synthesis from the shared inputs --------
func test_bars_band_level_from_energies() -> void:
	var BarsScript := load("res://scripts/visualizer/bars_visualizer.gd")
	# Left edge is driven by bass, centre by mid, right edge by treble.
	assert_almost_eq(BarsScript.band_level_at(0.0, 1.0, 0.0, 0.0), 1.0, 0.0001, "left edge = bass")
	assert_almost_eq(BarsScript.band_level_at(0.5, 0.0, 1.0, 0.0), 1.0, 0.0001, "centre = mid")
	assert_almost_eq(BarsScript.band_level_at(1.0, 0.0, 0.0, 1.0), 1.0, 0.0001, "right edge = treble")
	# Silence everywhere → flat zero field.
	assert_eq(BarsScript.band_level_at(0.3, 0.0, 0.0, 0.0), 0.0)
