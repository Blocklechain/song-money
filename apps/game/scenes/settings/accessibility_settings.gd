# AccessibilitySettings — the PLAYER-facing accessibility & performance screen
# (SPEC §7 "reduced-effects settings for low-power devices and motion-sensitive
# users", §2/§3 readability/contrast). Phase 5, palette-accessibility slice.
#
# Every control feeds the shared config every visualizer reads: the reduced-
# effects / reduced-motion / no-flash / intensity-ceiling / readability-dim /
# perf-tier knobs persist into VisualizerSettings (user://visualizer_settings.json)
# and the colorblind-safe / high-contrast color aids persist alongside; a change
# commits immediately and, through AccessibilityStore, nudges CalibrationStore so
# every LIVE visualizer re-reads the settings without a restart.
#
# The live preview is a real mode mounted through the registry, configured with
# the player's current settings AND the color aids applied, so the player SEES the
# effect of each toggle (dimmer, calmer, higher-contrast, colorblind-safe) before
# leaving the screen. The player ceiling only ever lowers the artist intensity,
# never raises it (SPEC §7).
extends Control

signal closed

var _store: AccessibilityStore = null

var _preview_viewport: SubViewport = null
var _preview_bg: ColorRect = null
var _preview_vis: Visualizer = null
var _registry: VisualizerRegistry = VisualizerRegistry.new()
var _preview_time_ms: int = 0
# A vivid sample artist palette so the colorblind / contrast aids are visible.
var _sample_palette: VisualizerPalette = VisualizerPalette.default()

var _dim_value_label: Label = null

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_store = AccessibilityStore.new()
	_build_ui()
	_mount_preview()

func _process(_delta: float) -> void:
	if _preview_vis == null:
		return
	_preview_time_ms += int(_delta * 1000.0)
	_preview_vis.render_frame(VisualizerPreviewDriver.synth(_preview_time_ms))

# ===========================================================================
# preview
# ===========================================================================

func _preview_config() -> VisualizerRuntimeConfig:
	var cfg := VisualizerRuntimeConfig.new()
	cfg.mode = VisualizerMode.DEFAULT
	cfg.intensity = VisualizerSettings.INTENSITY_INTENSE   # artist "wants" max; ceiling clamps it
	cfg.palette = _store.effective_palette(_sample_palette)
	cfg.settings = _store.settings
	return cfg

func _mount_preview() -> void:
	if _preview_viewport == null:
		return
	if _preview_vis != null:
		_preview_vis.queue_free()
		_preview_vis = null
	var vis := _registry.create(VisualizerMode.DEFAULT)
	if vis == null:
		return
	vis.autonomous = false
	vis.behind_z_index = 0
	_preview_vis = vis
	_preview_viewport.add_child(vis)
	vis.configure(_preview_config())
	_refresh_preview_bg()

func _apply() -> void:
	# Persist + propagate, then re-read into the preview so it reflects reality.
	_store.commit()
	if _preview_vis != null:
		_preview_vis.configure(_preview_config())
	_refresh_preview_bg()

func _refresh_preview_bg() -> void:
	if _preview_bg != null:
		_preview_bg.color = _store.effective_palette(_sample_palette).background

# ===========================================================================
# UI
# ===========================================================================

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = SmTheme.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 16)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 36)
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(root)
	scroll.add_child(margin)

	root.add_child(SmTheme.make_label("Accessibility & Performance", SmTheme.SIZE_TITLE, SmTheme.VIOLET))
	root.add_child(SmTheme.make_label(
		"These settings apply to every visualizer and can only calm it, never intensify it.",
		SmTheme.SIZE_LABEL, SmTheme.MUTED))

	var vc := SubViewportContainer.new()
	vc.stretch = true
	vc.custom_minimum_size = Vector2(0, 440)
	vc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(vc)
	_preview_viewport = SubViewport.new()
	_preview_viewport.size = Vector2i(1008, 440)
	_preview_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vc.add_child(_preview_viewport)
	_preview_bg = ColorRect.new()
	_preview_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_preview_bg.color = _sample_palette.background
	_preview_bg.z_index = -50
	_preview_viewport.add_child(_preview_bg)

	# --- toggles -------------------------------------------------------------
	_add_toggle(root, "Reduced effects", "Simplest, lowest-power rendering.",
		_store.settings.reduced_effects, _on_reduced_effects)
	_add_toggle(root, "Reduced motion", "No screen shake, parallax, rotation or zoom pulses.",
		_store.settings.reduced_motion, _on_reduced_motion)
	_add_toggle(root, "No flashing", "No strobe or full-screen flashes (photosensitivity).",
		_store.settings.no_flash, _on_no_flash)
	_add_toggle(root, "High contrast", "Brighten visualizer colors against the background.",
		_store.high_contrast, _on_high_contrast)

	# --- max intensity -------------------------------------------------------
	root.add_child(SmTheme.make_label("Maximum intensity", SmTheme.SIZE_HEADING))
	var intensity_opt := OptionButton.new()
	for i in VisualizerSettings.INTENSITY_ORDER.size():
		intensity_opt.add_item((VisualizerSettings.INTENSITY_ORDER[i] as String).capitalize(), i)
	intensity_opt.select(VisualizerSettings.INTENSITY_ORDER.find(_store.settings.max_intensity))
	intensity_opt.item_selected.connect(_on_max_intensity)
	root.add_child(intensity_opt)

	# --- difficulty assist (SPEC §9) -----------------------------------------
	root.add_child(SmTheme.make_label("Difficulty assist", SmTheme.SIZE_HEADING))
	var assist_opt := OptionButton.new()
	for i in AccessibilityStore.ASSIST_CHOICES.size():
		assist_opt.add_item((AccessibilityStore.ASSIST_CHOICES[i] as String).capitalize(), i)
	assist_opt.select(AccessibilityStore.ASSIST_CHOICES.find(_store.assist_pref))
	assist_opt.item_selected.connect(_on_assist)
	root.add_child(assist_opt)
	root.add_child(SmTheme.make_label(
		"Adaptive auto-tunes the hit window to how you're playing. Or pin a tier: " +
		"Strict is tightest, Beginner is most forgiving. Affects casual play only — " +
		"ranked scores are always judged strictly.",
		SmTheme.SIZE_SMALL, SmTheme.MUTED))

	# --- perf tier -----------------------------------------------------------
	root.add_child(SmTheme.make_label("Performance", SmTheme.SIZE_HEADING))
	var perf_opt := OptionButton.new()
	for i in AccessibilityStore.PERF_CHOICES.size():
		perf_opt.add_item((AccessibilityStore.PERF_CHOICES[i] as String).capitalize(), i)
	perf_opt.select(AccessibilityStore.PERF_CHOICES.find(_store.perf_choice()))
	perf_opt.item_selected.connect(_on_perf)
	root.add_child(perf_opt)
	root.add_child(SmTheme.make_label(
		"Auto picks a tier for your device. Low reduces particle and segment counts.",
		SmTheme.SIZE_SMALL, SmTheme.MUTED))

	# --- colorblind ----------------------------------------------------------
	root.add_child(SmTheme.make_label("Colorblind-safe palette", SmTheme.SIZE_HEADING))
	var cb_opt := OptionButton.new()
	for i in PaletteAccessibility.CB_MODES.size():
		cb_opt.add_item((PaletteAccessibility.CB_MODES[i] as String).capitalize(), i)
	cb_opt.select(PaletteAccessibility.CB_MODES.find(_store.colorblind_mode))
	cb_opt.item_selected.connect(_on_colorblind)
	root.add_child(cb_opt)

	# --- gameplay dim --------------------------------------------------------
	root.add_child(SmTheme.make_label("Visualizer opacity (readability)", SmTheme.SIZE_HEADING))
	var dim_row := HBoxContainer.new()
	dim_row.add_theme_constant_override("separation", 16)
	var dim := HSlider.new()
	dim.min_value = 0.0
	dim.max_value = 1.0
	dim.step = 0.05
	dim.value = _store.settings.gameplay_dim
	dim.custom_minimum_size = Vector2(520, 40)
	dim.value_changed.connect(_on_dim)
	dim_row.add_child(dim)
	_dim_value_label = SmTheme.make_label(_dim_text(_store.settings.gameplay_dim), SmTheme.SIZE_BODY)
	dim_row.add_child(_dim_value_label)
	root.add_child(dim_row)

	# --- actions -------------------------------------------------------------
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 16)
	var reset_btn := SmTheme.make_button("Reset", SmTheme.MUTED)
	reset_btn.pressed.connect(_on_reset)
	actions.add_child(reset_btn)
	var back_btn := SmTheme.make_button("Back", SmTheme.CYAN)
	back_btn.pressed.connect(_on_back)
	actions.add_child(back_btn)
	root.add_child(actions)

func _add_toggle(parent: Control, title: String, hint: String, value: bool, cb: Callable) -> void:
	var box := VBoxContainer.new()
	var check := CheckButton.new()
	check.text = title
	check.button_pressed = value
	check.add_theme_font_size_override("font_size", SmTheme.SIZE_BODY)
	check.toggled.connect(cb)
	box.add_child(check)
	box.add_child(SmTheme.make_label(hint, SmTheme.SIZE_SMALL, SmTheme.MUTED))
	parent.add_child(box)

func _dim_text(v: float) -> String:
	return "%d%%" % int(round(v * 100.0))

# ===========================================================================
# handlers (mutate store → commit → re-preview)
# ===========================================================================

func _on_reduced_effects(v: bool) -> void:
	_store.set_reduced_effects(v)
	_apply()

func _on_reduced_motion(v: bool) -> void:
	_store.set_reduced_motion(v)
	_apply()

func _on_no_flash(v: bool) -> void:
	_store.set_no_flash(v)
	_apply()

func _on_high_contrast(v: bool) -> void:
	_store.set_high_contrast(v)
	_apply()

func _on_max_intensity(index: int) -> void:
	if index >= 0 and index < VisualizerSettings.INTENSITY_ORDER.size():
		_store.set_max_intensity(VisualizerSettings.INTENSITY_ORDER[index])
	_apply()

func _on_assist(index: int) -> void:
	if index >= 0 and index < AccessibilityStore.ASSIST_CHOICES.size():
		_store.set_assist_pref(AccessibilityStore.ASSIST_CHOICES[index])
	_apply()

func _on_perf(index: int) -> void:
	if index >= 0 and index < AccessibilityStore.PERF_CHOICES.size():
		_store.set_perf_choice(AccessibilityStore.PERF_CHOICES[index])
	_apply()

func _on_colorblind(index: int) -> void:
	if index >= 0 and index < PaletteAccessibility.CB_MODES.size():
		_store.set_colorblind_mode(PaletteAccessibility.CB_MODES[index])
	_apply()

func _on_dim(v: float) -> void:
	_store.set_gameplay_dim(v)
	if _dim_value_label != null:
		_dim_value_label.text = _dim_text(v)
	_apply()

func _on_reset() -> void:
	_store.reset()
	# Rebuild the UI so every control reflects the reset values.
	for c in get_children():
		c.queue_free()
	_preview_viewport = null
	_preview_bg = null
	_preview_vis = null
	_build_ui()
	_mount_preview()

func _on_back() -> void:
	if closed.get_connections().size() > 0:
		closed.emit()
	else:
		GameFlow.to_state(GameFlow.State.WORLD_BOARD)
