# CalibrationScreen — the calibration experience (SPEC §5).
#
# Two measurements, both persisted locally via the core CalibrationStore so the
# Conductor applies them on the next play:
#
#   1. AUDIO LATENCY — tap-to-the-beat. A steady metronome plays from a looping
#      click track; the player taps along. Each tap is timestamped from the
#      AUDIO PLAYBACK POSITION (get_playback_position + time_since_last_mix -
#      output_latency), never from frame delta — the same audio-position clock
#      the Conductor uses (SPEC §5). CalibrationMath turns the sampled taps into
#      one robust latency figure, which becomes GameConfig.audio_latency_ms.
#
#   2. VISUAL OFFSET — a visual nudge. A marker scrolls to a judgment line and
#      flashes; the player shifts the offset until the flash matches what they
#      hear. (This preview's animation is presentation-only; it is NOT the music
#      clock — SPEC §5 forbids frame time only as the authoritative clock.)
#
# Plus manual fine-tuning for both, a Bluetooth note, Reset, and Save & Back.
# Autoloads are the only cross-subsystem dependency: CalibrationStore (persist),
# GameFlow (navigation). No hard reference to Conductor/Judge/ScoreKeeper.
#
# UI is built in code so the scene file stays a single node — no fragile
# node paths to keep in sync.
extends Control

# Emitted when the player taps Save & back. When the Settings hub opens this
# screen as a child overlay it listens for this to restore its menu; standalone
# (no listener) the screen falls through to GameFlow, exactly like the other
# settings sub-screens.
signal closed

const TARGET_TAPS := 16
const BPM := 120.0
const BEATS_IN_LOOP := 8
const FINE_STEP_MS := 1.0
const COARSE_STEP_MS := 5.0

# Brand palette (SPEC §3): deep midnight + electric accents.
const COL_BG := Color("0a0a14")
const COL_PANEL := Color(0.12, 0.10, 0.22, 0.85)
const COL_VIOLET := Color("8b5cf6")
const COL_CYAN := Color("22d3ee")
const COL_MAGENTA := Color("e879f9")
const COL_TEXT := Color(0.92, 0.93, 1.0)
const COL_DIM := Color(0.62, 0.64, 0.78)

var _audio: AudioStreamPlayer
var _period_ms: float = 60000.0 / BPM
var _taps: Array[float] = []
var _measuring := false
var _last_result: Dictionary = {}

# Visual-preview animation phase (presentation only).
var _preview_phase := 0.0
var _preview: Control

# Cached label refs updated as state changes.
var _tap_status: Label
var _audio_result: Label
var _audio_value: Label
var _visual_value: Label
var _visual_slider: HSlider

func _ready() -> void:
	set_process(true)
	_period_ms = 60000.0 / BPM
	_audio = AudioStreamPlayer.new()
	_audio.stream = _build_metronome(BPM, BEATS_IN_LOOP)
	add_child(_audio)
	_build_ui()
	_refresh_values()

# ---------------------------------------------------------------------------
# UI construction
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	anchor_right = 1.0
	anchor_bottom = 1.0

	var bg := ColorRect.new()
	bg.color = COL_BG
	bg.anchor_right = 1.0
	bg.anchor_bottom = 1.0
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var margin := MarginContainer.new()
	margin.anchor_right = 1.0
	margin.anchor_bottom = 1.0
	margin.add_theme_constant_override("margin_left", 48)
	margin.add_theme_constant_override("margin_right", 48)
	margin.add_theme_constant_override("margin_top", 64 + int(SmSafeArea.top()))
	margin.add_theme_constant_override("margin_bottom", 48)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 28)
	margin.add_child(root)

	root.add_child(_make_title("Calibration"))
	root.add_child(_make_subtitle("Line the game up with what you hear and see. Your settings are saved on this device."))

	root.add_child(_build_audio_section())
	root.add_child(_build_visual_section())
	root.add_child(_build_bluetooth_note())
	root.add_child(_build_footer())

func _build_audio_section() -> Control:
	var panel := _make_panel()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)

	box.add_child(_make_heading("1 · Audio latency", COL_CYAN))
	box.add_child(_make_body("Press Start, then tap the pad on every beat. We measure how far your taps land from the click and compensate for it."))

	var start_btn := _make_button("Start tapping")
	start_btn.pressed.connect(_on_start_pressed)
	box.add_child(start_btn)

	var tap_pad := _make_button("● TAP")
	tap_pad.custom_minimum_size = Vector2(0, 160)
	tap_pad.add_theme_font_size_override("font_size", 56)
	tap_pad.pressed.connect(_on_tap)
	box.add_child(tap_pad)

	_tap_status = _make_body("Not measuring.")
	box.add_child(_tap_status)

	_audio_result = _make_body("")
	_audio_result.add_theme_color_override("font_color", COL_MAGENTA)
	box.add_child(_audio_result)

	# Manual fine-tune row.
	box.add_child(_make_stepper_row(
		"Audio offset",
		func(): return "_audio_value",
		_on_audio_adjust))
	return panel

func _build_visual_section() -> Control:
	var panel := _make_panel()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)

	box.add_child(_make_heading("2 · Visual offset", COL_VIOLET))
	box.add_child(_make_body("Nudge until the pulse reaches the line exactly when you'd expect the beat."))

	_preview = Control.new()
	_preview.custom_minimum_size = Vector2(0, 180)
	_preview.draw.connect(_draw_preview)
	box.add_child(_preview)

	_visual_slider = HSlider.new()
	_visual_slider.min_value = -GameConfig.LATENCY_LIMIT_MS
	_visual_slider.max_value = GameConfig.LATENCY_LIMIT_MS
	_visual_slider.step = 1.0
	_visual_slider.value_changed.connect(_on_visual_slider)
	box.add_child(_visual_slider)

	box.add_child(_make_stepper_row(
		"Visual offset",
		func(): return "_visual_value",
		_on_visual_adjust))
	return panel

func _build_bluetooth_note() -> Control:
	var panel := _make_panel()
	var l := _make_body("Bluetooth / wireless headphones and speakers add their own delay — often 100–300 ms. If you switch audio output, run the audio-latency test again.")
	l.add_theme_color_override("font_color", COL_DIM)
	panel.add_child(l)
	return panel

func _build_footer() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)

	var reset_btn := _make_button("Reset to defaults")
	reset_btn.pressed.connect(_on_reset)
	row.add_child(reset_btn)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	var save_btn := _make_button("Save & back")
	save_btn.pressed.connect(_on_save_back)
	row.add_child(save_btn)
	return row

# ---------------------------------------------------------------------------
# Audio-latency measurement (tap-to-the-beat)
# ---------------------------------------------------------------------------

func _on_start_pressed() -> void:
	_taps.clear()
	_measuring = true
	_last_result = {}
	_audio_result.text = ""
	if _audio.stream != null:
		_audio.play()
	_update_tap_status()

func _on_tap() -> void:
	if not _measuring:
		return
	var t := _tap_time_ms()
	if t < 0.0:
		return
	_taps.append(t)
	_update_tap_status()
	if _taps.size() >= TARGET_TAPS:
		_finish_measuring()

# Authoritative tap timestamp from the audio clock (SPEC §5): the position the
# player is actually HEARING right now, in ms. Never frame delta.
func _tap_time_ms() -> float:
	if not _audio.playing:
		return -1.0
	var pos := _audio.get_playback_position()
	pos += AudioServer.get_time_since_last_mix()
	pos -= AudioServer.get_output_latency()
	return pos * 1000.0

func _finish_measuring() -> void:
	_measuring = false
	_audio.stop()
	_last_result = CalibrationMath.compute_offset_uniform(_taps, _period_ms)
	if _last_result.get("ok", false):
		CalibrationStore.set_audio_latency_ms(_last_result.offset_ms)
		_audio_result.text = "Measured %+0.0f ms (applied). Spread ±%0.0f ms, %d/%d taps used." % [
			_last_result.offset_ms, _last_result.stddev_ms,
			_last_result.used, _last_result.sample_count]
	else:
		_audio_result.text = "Not enough clean taps — press Start and try again."
	_refresh_values()
	_update_tap_status()

func _update_tap_status() -> void:
	if _measuring:
		_tap_status.text = "Tap on the beat…  %d / %d" % [_taps.size(), TARGET_TAPS]
	elif _taps.is_empty():
		_tap_status.text = "Not measuring."
	else:
		_tap_status.text = "Done. Re-run any time, or fine-tune below."

# ---------------------------------------------------------------------------
# Manual fine-tuning
# ---------------------------------------------------------------------------

func _on_audio_adjust(delta_ms: float) -> void:
	CalibrationStore.set_audio_latency_ms(CalibrationStore.audio_latency_ms() + delta_ms)
	_refresh_values()

func _on_visual_adjust(delta_ms: float) -> void:
	CalibrationStore.set_visual_offset_ms(CalibrationStore.visual_offset_ms() + delta_ms)
	_refresh_values()

func _on_visual_slider(value: float) -> void:
	# Avoid feedback when we set the slider programmatically in _refresh_values.
	if absf(value - CalibrationStore.visual_offset_ms()) < 0.5:
		return
	CalibrationStore.set_visual_offset_ms(value)
	_refresh_values()

func _refresh_values() -> void:
	if _audio_value != null:
		_audio_value.text = "%+0.0f ms" % CalibrationStore.audio_latency_ms()
	if _visual_value != null:
		_visual_value.text = "%+0.0f ms" % CalibrationStore.visual_offset_ms()
	if _visual_slider != null and absf(_visual_slider.value - CalibrationStore.visual_offset_ms()) >= 0.5:
		_visual_slider.set_value_no_signal(CalibrationStore.visual_offset_ms())

# ---------------------------------------------------------------------------
# Footer actions
# ---------------------------------------------------------------------------

func _on_reset() -> void:
	CalibrationStore.reset()
	_taps.clear()
	_measuring = false
	_audio.stop()
	_audio_result.text = "Reset to defaults."
	_refresh_values()
	_update_tap_status()

func _on_save_back() -> void:
	# Every mutation already persisted through CalibrationStore; make the write
	# explicit, then hand back to the flow state machine.
	CalibrationStore.save_config()
	_audio.stop()
	# Prefer the overlay host (Settings hub) if one is listening; otherwise return
	# through the flow machine to the Settings hub (not the old dead MENU state).
	if closed.get_connections().size() > 0:
		closed.emit()
	elif GameFlow != null:
		GameFlow.to_state(GameFlow.State.SETTINGS)

# ---------------------------------------------------------------------------
# Visual-offset preview (presentation-only animation)
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	_preview_phase += delta
	if _preview != null:
		_preview.queue_redraw()

func _draw_preview() -> void:
	var size := _preview.size
	if size.x <= 0.0 or size.y <= 0.0:
		return
	var line_y := size.y * 0.72
	# Judgment line.
	_preview.draw_line(Vector2(0, line_y), Vector2(size.x, line_y), COL_CYAN, 3.0)

	# Marker falls on a 1s loop; the visual offset shifts WHEN it lands relative
	# to the audible beat, so the player can line the two up.
	var beat_period := 1.0
	var offset_s: float = CalibrationStore.visual_offset_ms() / 1000.0
	var phase := fposmod(_preview_phase + offset_s, beat_period) / beat_period
	var marker_y := lerpf(size.y * 0.08, line_y, phase)
	# Keep the marker centered horizontally.
	var cx := size.x * 0.5
	_preview.draw_circle(Vector2(cx, marker_y), 16.0, COL_MAGENTA)

	# Flash ring at the line when the marker lands (small window around phase 1).
	if phase > 0.92:
		var glow: float = (phase - 0.92) / 0.08
		_preview.draw_arc(Vector2(cx, line_y), 26.0 + glow * 20.0, 0.0, TAU, 32,
			Color(COL_VIOLET.r, COL_VIOLET.g, COL_VIOLET.b, 1.0 - glow), 4.0)

# ---------------------------------------------------------------------------
# Metronome click-track synthesis
# ---------------------------------------------------------------------------

# Builds a looping 16-bit mono click track: one accented click per beat.
func _build_metronome(bpm: float, beats: int) -> AudioStreamWAV:
	var rate := 44100
	var period_s := 60.0 / bpm
	var total_frames := int(round(period_s * beats * rate))
	var data := PackedByteArray()
	data.resize(total_frames * 2)
	var click_len := int(0.035 * rate)
	for b in range(beats):
		var start := int(round(b * period_s * rate))
		var freq := 1760.0 if b == 0 else 1200.0
		for i in range(click_len):
			var fi := start + i
			if fi >= total_frames:
				break
			var t := float(i) / rate
			var env := exp(-t * 45.0)
			var sample := sin(TAU * freq * t) * env * 0.6
			var v := int(clampf(sample, -1.0, 1.0) * 32767.0)
			data[fi * 2] = v & 0xFF
			data[fi * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = total_frames
	return wav

# ---------------------------------------------------------------------------
# Small UI builders (brand-styled)
# ---------------------------------------------------------------------------

func _make_title(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 64)
	l.add_theme_color_override("font_color", COL_TEXT)
	return l

func _make_subtitle(text: String) -> Label:
	var l := _make_body(text)
	l.add_theme_color_override("font_color", COL_DIM)
	return l

func _make_heading(text: String, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 36)
	l.add_theme_color_override("font_color", color)
	return l

func _make_body(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 26)
	l.add_theme_color_override("font_color", COL_TEXT)
	return l

func _make_panel() -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = COL_PANEL
	sb.set_corner_radius_all(20)
	sb.set_content_margin_all(22)
	sb.border_color = Color(COL_VIOLET.r, COL_VIOLET.g, COL_VIOLET.b, 0.35)
	sb.set_border_width_all(1)
	p.add_theme_stylebox_override("panel", sb)
	return p

func _make_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 30)
	b.custom_minimum_size = Vector2(0, 64)
	return b

# Builds a "[label]  [-5] [-1]  value  [+1] [+5]" stepper row. `value_ref`
# returns the name of the member to store the value Label into.
func _make_stepper_row(label_text: String, value_ref: Callable, on_adjust: Callable) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)

	var name := Label.new()
	name.text = label_text
	name.add_theme_font_size_override("font_size", 26)
	name.add_theme_color_override("font_color", COL_DIM)
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name)

	row.add_child(_make_step_button("−5", on_adjust, -COARSE_STEP_MS))
	row.add_child(_make_step_button("−1", on_adjust, -FINE_STEP_MS))

	var value := Label.new()
	value.text = "+0 ms"
	value.add_theme_font_size_override("font_size", 28)
	value.add_theme_color_override("font_color", COL_TEXT)
	value.custom_minimum_size = Vector2(120, 0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(value)
	set(value_ref.call(), value)

	row.add_child(_make_step_button("+1", on_adjust, FINE_STEP_MS))
	row.add_child(_make_step_button("+5", on_adjust, COARSE_STEP_MS))
	return row

func _make_step_button(text: String, on_adjust: Callable, amount: float) -> Button:
	var b := _make_button(text)
	b.custom_minimum_size = Vector2(72, 56)
	b.pressed.connect(func(): on_adjust.call(amount))
	return b
