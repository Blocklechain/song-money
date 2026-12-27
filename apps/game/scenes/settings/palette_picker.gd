# PalettePicker — the ARTIST-facing visualizer palette picker + live preview
# (SPEC §7 "artist customization: primary/secondary/accent/background colors,
# selection, intensity preset … artists can preview visualizer + palette before
# publishing"). Phase 5, palette-accessibility slice.
#
# It edits a VisualizerConfig (mode + palette + intensity) and shows a LIVE
# preview of the chosen mode rendering that palette, driven by a synthetic groove
# (VisualizerPreviewDriver) because no song is playing here. "Save default"
# persists the config via VisualizerDefaultStore so the picker reopens on it; the
# per-song attachment is the Phase-6 campaign tooling's job (this screen only
# produces + previews the config).
#
# The preview mounts the real mode through VisualizerRegistry, so it exercises the
# exact framework a gameplay scene does — proving the palette truly applies to a
# visualizer. The preview uses full-fidelity preview settings (gameplay_dim = 1)
# so the artist judges colors directly; the in-game readability dim (SPEC §7) is
# applied by the gameplay host at play time, not here.
extends Control

signal closed

var _mode: String = VisualizerMode.DEFAULT
var _intensity: String = VisualizerSettings.DEFAULT_INTENSITY
var _palette: VisualizerPalette = VisualizerPalette.default()

var _preview_viewport: SubViewport = null
var _preview_bg: ColorRect = null
var _preview_vis: Visualizer = null
var _registry: VisualizerRegistry = VisualizerRegistry.new()
var _preview_settings: VisualizerSettings = _make_preview_settings()
var _preview_time_ms: int = 0

var _status: Label = null
var _mode_option: OptionButton = null
var _intensity_option: OptionButton = null
var _color_buttons: Dictionary = {}   # role -> ColorPickerButton

static func _make_preview_settings() -> VisualizerSettings:
	# Full-fidelity artist preview: no player reductions, no readability dim.
	var s := VisualizerSettings.new()
	s.gameplay_dim = 1.0
	s.max_intensity = VisualizerSettings.INTENSITY_INTENSE
	return s

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_load_saved()
	_build_ui()
	_mount_preview(_mode)

func _process(_delta: float) -> void:
	if _preview_vis == null:
		return
	_preview_time_ms += int(_delta * 1000.0)
	_preview_vis.render_frame(VisualizerPreviewDriver.synth(_preview_time_ms))

# ===========================================================================
# state
# ===========================================================================

func _load_saved() -> void:
	var cfg := VisualizerDefaultStore.load_config_dict()
	_mode = VisualizerMode.normalize(DtoUtil.s(cfg, "mode", VisualizerMode.DEFAULT))
	_intensity = DtoUtil.s(cfg, "intensity", VisualizerSettings.DEFAULT_INTENSITY)
	if not VisualizerSettings.INTENSITY_ORDER.has(_intensity):
		_intensity = VisualizerSettings.DEFAULT_INTENSITY
	_palette = VisualizerPalette.from_dict(DtoUtil.obj(cfg, "palette"))

func current_config_dict() -> Dictionary:
	return VisualizerDefaultStore.make_config_dict(_mode, _palette, _intensity)

func _runtime_config() -> VisualizerRuntimeConfig:
	return VisualizerDefaultStore.to_runtime(current_config_dict(), _preview_settings)

# ===========================================================================
# preview
# ===========================================================================

func _mount_preview(mode: String) -> void:
	if _preview_viewport == null:
		return
	if _preview_vis != null:
		_preview_vis.queue_free()
		_preview_vis = null
	var vis := _registry.create(mode)
	if vis == null:
		return
	vis.autonomous = false          # we push synthetic frames ourselves
	vis.behind_z_index = 0          # in the isolated preview viewport, sit above the bg
	_preview_vis = vis
	_preview_viewport.add_child(vis)
	vis.configure(_runtime_config())
	_refresh_preview_bg()

func _reconfigure_preview() -> void:
	if _preview_vis != null:
		_preview_vis.configure(_runtime_config())
	_refresh_preview_bg()

func _refresh_preview_bg() -> void:
	if _preview_bg != null:
		_preview_bg.color = _palette.background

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
	root.add_theme_constant_override("separation", 18)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 36)
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(root)
	scroll.add_child(margin)

	root.add_child(SmTheme.make_label("Visualizer Palette", SmTheme.SIZE_TITLE, SmTheme.VIOLET))
	root.add_child(SmTheme.make_label(
		"Pick a visualizer and its colors. The preview reacts to a sample groove.",
		SmTheme.SIZE_LABEL, SmTheme.MUTED))

	# --- live preview --------------------------------------------------------
	var vc := SubViewportContainer.new()
	vc.stretch = true
	vc.custom_minimum_size = Vector2(0, 520)
	vc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(vc)
	_preview_viewport = SubViewport.new()
	_preview_viewport.size = Vector2i(1008, 520)
	_preview_viewport.transparent_bg = false
	_preview_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vc.add_child(_preview_viewport)
	_preview_bg = ColorRect.new()
	_preview_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_preview_bg.color = _palette.background
	_preview_bg.z_index = -50
	_preview_viewport.add_child(_preview_bg)

	# --- mode + intensity ----------------------------------------------------
	root.add_child(SmTheme.make_label("Mode", SmTheme.SIZE_HEADING))
	_mode_option = OptionButton.new()
	for i in VisualizerMode.ALL.size():
		var m: String = VisualizerMode.ALL[i]
		_mode_option.add_item(m.capitalize(), i)
		if m == _mode:
			_mode_option.select(i)
	_mode_option.item_selected.connect(_on_mode_selected)
	root.add_child(_mode_option)

	root.add_child(SmTheme.make_label("Intensity", SmTheme.SIZE_HEADING))
	_intensity_option = OptionButton.new()
	for i in VisualizerSettings.INTENSITY_ORDER.size():
		var it: String = VisualizerSettings.INTENSITY_ORDER[i]
		_intensity_option.add_item(it.capitalize(), i)
		if it == _intensity:
			_intensity_option.select(i)
	_intensity_option.item_selected.connect(_on_intensity_selected)
	root.add_child(_intensity_option)

	# --- colors --------------------------------------------------------------
	root.add_child(SmTheme.make_label("Colors", SmTheme.SIZE_HEADING))
	_add_color_row(root, "primary", "Primary", _palette.primary)
	_add_color_row(root, "secondary", "Secondary", _palette.secondary)
	_add_color_row(root, "accent", "Accent", _palette.accent)
	_add_color_row(root, "background", "Background", _palette.background)

	# --- actions -------------------------------------------------------------
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 16)
	var save_btn := SmTheme.make_button("Save default", SmTheme.VIOLET, true)
	save_btn.pressed.connect(_on_save)
	actions.add_child(save_btn)
	var reset_btn := SmTheme.make_button("Reset", SmTheme.MUTED)
	reset_btn.pressed.connect(_on_reset)
	actions.add_child(reset_btn)
	var back_btn := SmTheme.make_button("Back", SmTheme.CYAN)
	back_btn.pressed.connect(_on_back)
	actions.add_child(back_btn)
	root.add_child(actions)

	_status = SmTheme.make_label("", SmTheme.SIZE_LABEL, SmTheme.GREEN)
	root.add_child(_status)

func _add_color_row(parent: Control, role: String, label: String, color: Color) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	var l := SmTheme.make_label(label, SmTheme.SIZE_BODY)
	l.custom_minimum_size = Vector2(260, 0)
	row.add_child(l)
	var picker := ColorPickerButton.new()
	picker.color = color
	picker.edit_alpha = false
	picker.custom_minimum_size = Vector2(220, 56)
	picker.color_changed.connect(_on_color_changed.bind(role))
	row.add_child(picker)
	_color_buttons[role] = picker
	parent.add_child(row)

# ===========================================================================
# handlers
# ===========================================================================

func _on_mode_selected(index: int) -> void:
	_mode = VisualizerMode.normalize(VisualizerMode.ALL[index] if index < VisualizerMode.ALL.size() else VisualizerMode.DEFAULT)
	_mount_preview(_mode)
	_mark_dirty()

func _on_intensity_selected(index: int) -> void:
	if index >= 0 and index < VisualizerSettings.INTENSITY_ORDER.size():
		_intensity = VisualizerSettings.INTENSITY_ORDER[index]
	_reconfigure_preview()
	_mark_dirty()

func _on_color_changed(color: Color, role: String) -> void:
	match role:
		"primary": _palette.primary = color
		"secondary": _palette.secondary = color
		"accent": _palette.accent = color
		"background": _palette.background = color
	_reconfigure_preview()
	_mark_dirty()

func _on_save() -> void:
	var ok := VisualizerDefaultStore.save_config_dict(current_config_dict())
	if _status != null:
		_status.add_theme_color_override("font_color", SmTheme.GREEN if ok else SmTheme.MAGENTA)
		_status.text = "Saved default palette." if ok else "Could not save."

func _on_reset() -> void:
	_mode = VisualizerMode.DEFAULT
	_intensity = VisualizerSettings.DEFAULT_INTENSITY
	_palette = VisualizerPalette.default()
	_sync_controls()
	_mount_preview(_mode)
	if _status != null:
		_status.add_theme_color_override("font_color", SmTheme.MUTED)
		_status.text = "Reset to brand default (unsaved)."

func _on_back() -> void:
	if closed.get_connections().size() > 0:
		closed.emit()
	else:
		GameFlow.to_state(GameFlow.State.WORLD_BOARD)

func _mark_dirty() -> void:
	if _status != null:
		_status.add_theme_color_override("font_color", SmTheme.MUTED)
		_status.text = "Unsaved changes."

func _sync_controls() -> void:
	if _mode_option != null:
		_mode_option.select(VisualizerMode.ALL.find(_mode))
	if _intensity_option != null:
		_intensity_option.select(VisualizerSettings.INTENSITY_ORDER.find(_intensity))
	_set_picker("primary", _palette.primary)
	_set_picker("secondary", _palette.secondary)
	_set_picker("accent", _palette.accent)
	_set_picker("background", _palette.background)

func _set_picker(role: String, color: Color) -> void:
	if _color_buttons.has(role):
		(_color_buttons[role] as ColorPickerButton).color = color
