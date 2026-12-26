# settings_scenes_test.gd — the Phase-5 palette-accessibility SCREENS (SPEC
# §7/§23). Proves headlessly that each screen loads, mounts a real visualizer
# preview through the registry, runs frames without error, and that:
#   * the palette picker's color edits APPLY to the live preview visualizer and
#     Save persists a round-tripping default config;
#   * the accessibility screen's reduced-effects / reduced-motion toggles and the
#     colorblind aid PROPAGATE into the preview visualizer the player sees.
# The subjective "distinctive / polished" look stays a human + device gate.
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
	var cs := _root().get_node_or_null(^"CalibrationStore")
	if cs != null and cs.has_method("set_reduced_effects") and cs.get("config") != null:
		cs.set_reduced_effects(false)

func _root() -> Node:
	var loop := Engine.get_main_loop()
	return (loop as SceneTree).root

# The headless --script harness does not pump frames, so add_child never fires
# _ready; drive it directly (mirrors the Phase-3/4 scene tests, which exercise a
# scene's methods without a live tree). The screens build their UI + preview in
# _ready without needing to be in the tree.
func _mount(path: String) -> Control:
	var scene := load(path)
	assert_not_null(scene, "%s loads" % path)
	var inst := scene.instantiate() as Control
	inst._ready()
	return inst

func _drop(inst: Node) -> void:
	inst.free()

# ===========================================================================
# palette picker
# ===========================================================================

func test_palette_picker_loads_and_previews() -> void:
	var picker := _mount("res://scenes/settings/palette_picker.tscn")
	assert_not_null(picker._preview_vis, "a preview visualizer is mounted")
	assert_eq(picker._preview_vis.mode(), "bars", "default preview mode is bars")
	# Running frames must not error (host-free, synthetic-driven preview).
	for i in 30:
		picker._process(0.016)
	_drop(picker)

func test_palette_picker_color_applies_to_visualizer() -> void:
	var picker := _mount("res://scenes/settings/palette_picker.tscn")
	picker._on_color_changed(Color("ff00aa"), "primary")
	picker._on_color_changed(Color("00ffcc"), "accent")
	assert_eq(picker._preview_vis.palette().primary, Color("ff00aa"), "color edit reaches the live visualizer")
	assert_eq(picker._preview_vis.palette().accent, Color("00ffcc"))
	_drop(picker)

func test_palette_picker_mode_switch_remounts() -> void:
	var picker := _mount("res://scenes/settings/palette_picker.tscn")
	# waveform has no impl yet → graceful bars fallback, but the preview survives.
	var idx: int = VisualizerMode.ALL.find("waveform")
	picker._on_mode_selected(idx)
	assert_not_null(picker._preview_vis, "preview still mounted after a mode switch")
	picker._process(0.016)
	_drop(picker)

func test_palette_picker_save_roundtrips() -> void:
	var picker := _mount("res://scenes/settings/palette_picker.tscn")
	picker._on_intensity_selected(VisualizerSettings.INTENSITY_ORDER.find("intense"))
	picker._on_color_changed(Color("abcdef"), "secondary")
	picker._on_save()
	var loaded := VisualizerDefaultStore.load_config_dict()
	assert_eq(loaded["intensity"], "intense")
	assert_eq(loaded["palette"]["secondary"], "#abcdef")
	_drop(picker)

# ===========================================================================
# accessibility screen
# ===========================================================================

func test_accessibility_loads_and_previews() -> void:
	var screen := _mount("res://scenes/settings/accessibility_settings.tscn")
	assert_not_null(screen._preview_vis, "a preview visualizer is mounted")
	for i in 30:
		screen._process(0.016)
	_drop(screen)

func test_accessibility_reduced_effects_propagates_to_preview() -> void:
	var screen := _mount("res://scenes/settings/accessibility_settings.tscn")
	assert_false(screen._preview_vis.is_reduced(), "starts un-reduced")
	screen._on_reduced_effects(true)
	assert_true(screen._preview_vis.is_reduced(), "toggle reaches the live preview")
	# And it persisted to the shared file every visualizer reads.
	assert_true(VisualizerSettings.load_shared().reduced_effects, "persisted to shared settings")
	_drop(screen)

func test_accessibility_motion_propagates_to_preview() -> void:
	var screen := _mount("res://scenes/settings/accessibility_settings.tscn")
	assert_false(screen._preview_vis.is_motion_reduced())
	screen._on_reduced_motion(true)
	assert_true(screen._preview_vis.is_motion_reduced(), "reduced-motion reaches the live preview")
	assert_true(VisualizerSettings.load_shared().reduced_motion)
	_drop(screen)

func test_accessibility_colorblind_applies_to_preview() -> void:
	var screen := _mount("res://scenes/settings/accessibility_settings.tscn")
	var cb_idx: int = PaletteAccessibility.CB_MODES.find(PaletteAccessibility.MODE_DEUTERANOPIA)
	screen._on_colorblind(cb_idx)
	var safe := PaletteAccessibility.safe_colors()
	assert_eq(screen._preview_vis.palette().primary, safe["primary"], "colorblind-safe palette reaches the preview")
	_drop(screen)

func test_accessibility_dim_clamped_and_applied() -> void:
	var screen := _mount("res://scenes/settings/accessibility_settings.tscn")
	screen._on_dim(0.25)
	assert_almost_eq(screen._preview_vis.gameplay_dim(), 0.25, 0.001, "dim reaches the preview")
	assert_almost_eq(VisualizerSettings.load_shared().gameplay_dim, 0.25, 0.001)
	_drop(screen)

func test_accessibility_never_raises_intensity() -> void:
	# The player ceiling can only lower the artist intensity, never raise it.
	var screen := _mount("res://scenes/settings/accessibility_settings.tscn")
	screen._on_max_intensity(VisualizerSettings.INTENSITY_ORDER.find("subtle"))
	# Preview artist intensity is "intense"; ceiling "subtle" must win downward.
	assert_eq(screen._preview_vis.effective_intensity(), "subtle", "ceiling clamps artist intensity down")
	_drop(screen)

# ===========================================================================
# settings hub
# ===========================================================================

func test_hub_opens_and_closes_subscreen() -> void:
	var hub := _mount("res://scenes/settings/settings_hub.tscn")
	hub._open(hub.PALETTE_PICKER)
	assert_not_null(hub._active_child, "a sub-screen is opened")
	assert_false(hub._menu.visible, "menu hidden while a sub-screen is open")
	# The sub-screen's Back (closed signal) returns to the hub.
	hub._active_child.closed.emit()
	assert_null(hub._active_child, "sub-screen closed")
	assert_true(hub._menu.visible, "menu shown again")
	_drop(hub)
