# settings_store_test.gd — Phase-5 palette-accessibility stores + the pure
# color-accessibility math (SPEC §7/§23). Proves headlessly:
#   * the artist VisualizerConfig round-trips through VisualizerDefaultStore and
#     builds a runtime config whose palette/intensity/mode match;
#   * the player AccessibilityStore round-trips VisualizerSettings + the color
#     aids, maps the auto/low/high perf choice, and propagation leaves the shared
#     VisualizerSettings file readable by every visualizer;
#   * PaletteAccessibility's contrast + colorblind transforms are correct.
# The subjective look / per-device perf remain an on-device gate (honest).
extends TestBase

func before_each() -> void:
	_clean()

func after_each() -> void:
	_clean()

func _clean() -> void:
	var dir := DirAccess.open("user://")
	if dir != null:
		for f in [
			VisualizerDefaultStore.SAVE_PATH.get_file(),
			VisualizerSettings.SAVE_PATH.get_file(),
			AccessibilityStore.PREFS_PATH.get_file(),
		]:
			if dir.file_exists(f):
				dir.remove(f)
	# Keep the shared Phase-2 reduced-effects toggle clean between tests so
	# VisualizerSettings.defaults() (which seeds from it) is deterministic.
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		var cs := (loop as SceneTree).root.get_node_or_null(^"CalibrationStore")
		if cs != null and cs.has_method("set_reduced_effects") and cs.get("config") != null:
			cs.set_reduced_effects(false)

# ===========================================================================
# VisualizerDefaultStore (artist config)
# ===========================================================================

func test_hex_and_palette_to_dict() -> void:
	assert_eq(VisualizerDefaultStore.hex(Color("ff0000")), "#ff0000")
	var p := VisualizerPalette.new()
	p.primary = Color("112233")
	p.secondary = Color("445566")
	p.accent = Color("778899")
	p.background = Color("aabbcc")
	var d := VisualizerDefaultStore.palette_to_dict(p)
	assert_eq(d["primary"], "#112233")
	assert_eq(d["background"], "#aabbcc")

func test_default_config_is_brand() -> void:
	var d := VisualizerDefaultStore.default_config_dict()
	assert_eq(d["mode"], VisualizerMode.BARS)
	assert_eq(d["intensity"], VisualizerSettings.DEFAULT_INTENSITY)
	assert_eq(d["palette"]["primary"], "#7c3aed")

func test_config_roundtrip() -> void:
	var p := VisualizerPalette.new()
	p.primary = Color("ff8800")
	p.secondary = Color("00ff88")
	p.accent = Color("8800ff")
	p.background = Color("020308")
	var cfg := VisualizerDefaultStore.make_config_dict("tunnel", p, "intense")
	assert_true(VisualizerDefaultStore.save_config_dict(cfg))
	var loaded := VisualizerDefaultStore.load_config_dict()
	assert_eq(loaded["mode"], "tunnel")
	assert_eq(loaded["intensity"], "intense")
	assert_eq(loaded["palette"]["primary"], "#ff8800")
	assert_eq(loaded["palette"]["accent"], "#8800ff")
	assert_eq(loaded["palette"]["background"], "#020308")

func test_normalize_defaults_invalid() -> void:
	var d := VisualizerDefaultStore.normalize_dict({"mode": "nope", "intensity": "ludicrous"})
	assert_eq(d["mode"], VisualizerMode.DEFAULT, "unknown mode → bars")
	assert_eq(d["intensity"], VisualizerSettings.DEFAULT_INTENSITY, "unknown intensity → standard")

func test_load_defaults_when_absent() -> void:
	# _clean() removed the file; load must degrade to brand default, not crash.
	var d := VisualizerDefaultStore.load_config_dict()
	assert_eq(d["mode"], VisualizerMode.BARS)

func test_to_runtime_applies_config() -> void:
	var p := VisualizerPalette.new()
	p.primary = Color("ff0000")
	var cfg := VisualizerDefaultStore.make_config_dict("radial", p, "subtle")
	var rc := VisualizerDefaultStore.to_runtime(cfg, VisualizerSettings.new())
	assert_eq(rc.mode, "radial")
	assert_eq(rc.palette.primary, Color("ff0000"))
	assert_eq(rc.intensity, "subtle")

# ===========================================================================
# AccessibilityStore (player settings + color aids)
# ===========================================================================

func test_accessibility_roundtrip_and_propagate() -> void:
	var store := AccessibilityStore.new()
	store.set_reduced_effects(true)
	store.set_reduced_motion(true)
	store.set_no_flash(true)
	store.set_max_intensity("subtle")
	store.set_gameplay_dim(0.3)
	store.set_colorblind_mode(PaletteAccessibility.MODE_DEUTERANOPIA)
	store.set_high_contrast(true)
	assert_true(store.commit())

	# The shared VisualizerSettings file every visualizer reads reflects it.
	var shared := VisualizerSettings.load_shared()
	assert_true(shared.reduced_effects, "reduced_effects propagated to shared file")
	assert_true(shared.reduced_motion, "reduced_motion propagated to shared file")
	assert_true(shared.no_flash)
	assert_eq(shared.max_intensity, "subtle")
	assert_almost_eq(shared.gameplay_dim, 0.3)

	# A fresh store reloads the extra color prefs too.
	var reloaded := AccessibilityStore.new()
	assert_eq(reloaded.colorblind_mode, PaletteAccessibility.MODE_DEUTERANOPIA)
	assert_true(reloaded.high_contrast)

func test_perf_choice_mapping() -> void:
	var store := AccessibilityStore.new()
	store.set_perf_choice(AccessibilityStore.PERF_AUTO)
	assert_eq(store.settings.perf_tier, VisualizerSettings.PERF_MEDIUM, "auto resolves to medium")
	assert_eq(store.perf_choice(), AccessibilityStore.PERF_AUTO)
	store.set_perf_choice(VisualizerSettings.PERF_LOW)
	assert_eq(store.settings.perf_tier, VisualizerSettings.PERF_LOW)
	assert_eq(store.perf_choice(), VisualizerSettings.PERF_LOW)
	assert_true(store.settings.detail_scale() <= 0.4, "low tier trims element budget")
	store.set_perf_choice(VisualizerSettings.PERF_HIGH)
	assert_eq(store.perf_choice(), VisualizerSettings.PERF_HIGH)
	assert_almost_eq(store.settings.detail_scale(), 1.0)

func test_reset_restores_defaults() -> void:
	var store := AccessibilityStore.new()
	store.set_reduced_effects(true)
	store.set_high_contrast(true)
	store.set_colorblind_mode(PaletteAccessibility.MODE_TRITANOPIA)
	store.commit()
	store.reset()
	assert_false(store.settings.reduced_effects, "reset clears reduced_effects")
	assert_false(store.high_contrast)
	assert_eq(store.colorblind_mode, PaletteAccessibility.MODE_NONE)
	assert_eq(store.perf_choice(), AccessibilityStore.PERF_AUTO)

func test_effective_palette_passthrough_when_off() -> void:
	var store := AccessibilityStore.new()
	var p := VisualizerPalette.new()
	p.primary = Color("123456")
	var out := store.effective_palette(p)
	assert_eq(out.primary, Color("123456"), "no aid → palette unchanged")
	assert_false(store.has_color_aid())

func test_effective_palette_colorblind() -> void:
	var store := AccessibilityStore.new()
	store.set_colorblind_mode(PaletteAccessibility.MODE_PROTANOPIA)
	var out := store.effective_palette(VisualizerPalette.default())
	var safe := PaletteAccessibility.safe_colors()
	assert_eq(out.primary, safe["primary"], "colorblind mode swaps in the safe trio")
	assert_eq(out.accent, safe["accent"])
	assert_true(store.has_color_aid())

# ===========================================================================
# PaletteAccessibility (pure)
# ===========================================================================

func test_contrast_ratio_extremes() -> void:
	assert_almost_eq(PaletteAccessibility.contrast_ratio(Color.WHITE, Color.BLACK), 21.0, 0.1)
	assert_almost_eq(PaletteAccessibility.contrast_ratio(Color("808080"), Color("808080")), 1.0, 0.001)

func test_high_contrast_lifts_foreground() -> void:
	var bg := Color("05060f")
	var dim := Color("0a0a18")   # barely distinct from the near-black background
	var before := PaletteAccessibility.contrast_ratio(dim, bg)
	var lifted := PaletteAccessibility.ensure_contrast(dim, bg, PaletteAccessibility.HIGH_CONTRAST_RATIO)
	var after := PaletteAccessibility.contrast_ratio(lifted, bg)
	assert_true(after > before, "high contrast raises the ratio")
	assert_true(after >= PaletteAccessibility.HIGH_CONTRAST_RATIO - 0.05, "reaches the target ratio")

func test_high_contrast_noop_when_already_ok() -> void:
	var bg := Color("05060f")
	var bright := Color.WHITE
	var same := PaletteAccessibility.ensure_contrast(bright, bg, PaletteAccessibility.HIGH_CONTRAST_RATIO)
	assert_eq(same, bright, "already-passing color is unchanged")

func test_simulate_identity_and_bounds() -> void:
	var c := Color("7c3aed")
	assert_eq(PaletteAccessibility.simulate(c, PaletteAccessibility.MODE_NONE), c, "none = identity")
	var s := PaletteAccessibility.simulate(c, PaletteAccessibility.MODE_DEUTERANOPIA)
	assert_true(s.r >= 0.0 and s.r <= 1.0 and s.g >= 0.0 and s.g <= 1.0 and s.b >= 0.0 and s.b <= 1.0)

func test_safe_trio_stays_separable_under_cvd() -> void:
	# The whole point of the safe trio: its three colors remain distinguishable
	# under each simulated deficiency (a real aid, not just a relabel).
	var safe := PaletteAccessibility.safe_colors()
	for mode in [PaletteAccessibility.MODE_PROTANOPIA, PaletteAccessibility.MODE_DEUTERANOPIA, PaletteAccessibility.MODE_TRITANOPIA]:
		var ab := PaletteAccessibility.simulated_distance(safe["primary"], safe["secondary"], mode)
		var ac := PaletteAccessibility.simulated_distance(safe["primary"], safe["accent"], mode)
		var bc := PaletteAccessibility.simulated_distance(safe["secondary"], safe["accent"], mode)
		assert_true(ab > 0.1, "primary/secondary separable under %s (got %f)" % [mode, ab])
		assert_true(ac > 0.1, "primary/accent separable under %s (got %f)" % [mode, ac])
		assert_true(bc > 0.1, "secondary/accent separable under %s (got %f)" % [mode, bc])

# ===========================================================================
# VisualizerPreviewDriver (pure)
# ===========================================================================

func test_preview_synth_in_contract_bounds() -> void:
	for t in [0, 125, 250, 500, 1000, 3333]:
		var f := VisualizerPreviewDriver.synth(t)
		for v in [f.bass, f.mid, f.treble, f.amplitude, f.beat, f.transient]:
			assert_true(v >= 0.0 and v <= 1.0, "synth field in 0..1 at t=%d (got %f)" % [t, v])
		assert_eq(f.t_ms, t, "synth carries the preview time")

func test_preview_synth_deterministic() -> void:
	var a := VisualizerPreviewDriver.synth(777)
	var b := VisualizerPreviewDriver.synth(777)
	assert_almost_eq(a.bass, b.bass)
	assert_almost_eq(a.beat, b.beat)
