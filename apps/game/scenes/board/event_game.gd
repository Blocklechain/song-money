# EventGame — the musical event mini-game host (3 kinds), launched when the board
# token lands on an event tile. Reads GameFlow.pending_event.kind, runs the
# matching game, computes the reward via EventMiniGame (pure), stores it back on
# GameFlow.finish_board_event(), and returns to the board (which grants it).
#
# The three kinds are all musical and all distinct from Play Music:
#   1 ECHO         — repeat a short melody tapped out on 4 note pads (Simon).
#   2 KEEP THE BEAT — tap the pad on every pulse of a groove; scored on timing.
#   3 PITCH MATCH  — hear a target note, pick the pad that matches it.
#
# build() composes the scene without starting any timers (headless smoke-safe);
# _ready() builds then starts. All tone playback is procedural (TourSfx.to_wav).
extends Control

const ROUND_PADS := 4
const ECHO_LENGTH := 5
const BEAT_COUNT := 8
const BEAT_INTERVAL_MS := 560.0
const BEAT_WINDOW_MS := 180.0
const PITCH_ROUNDS := 3

var _kind := EventMiniGame.KIND_ECHO
var _return_to := GameFlow.State.WORLD_BOARD
var _built := false

# UI
var _title: Label
var _blurb: Label
var _status: Label
var _stage: Control
var _pads: Array = []                # pad buttons (Echo / Pitch)
var _tone_players: Array = []        # AudioStreamPlayer pool
var _tone_next := 0

# live state
var _echo_seq: Array = []
var _echo_input: Array = []
var _echo_locked := true
var _beat_start_ms := 0.0
var _beat_taps: Array = []
var _beat_active := false
var _pitch_rounds: Array = []
var _pitch_index := 0
var _pitch_answers: Array = []
var _finished := false

func _ready() -> void:
	var ev: Dictionary = GameFlow.pending_event
	_kind = int(ev.get("kind", EventMiniGame.KIND_ECHO))
	_return_to = int(ev.get("return_to", GameFlow.State.WORLD_BOARD))
	build()
	_start()

# Compose the scene (no timers). Safe to call headlessly.
func build() -> void:
	if _built:
		return
	_built = true
	set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(SmBackground.make())

	for i in range(4):
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_tone_players.append(p)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 48)
	margin.add_theme_constant_override("margin_right", 48)
	margin.add_theme_constant_override("margin_top", int(SmSafeArea.top()) + 24)
	margin.add_theme_constant_override("margin_bottom", int(SmSafeArea.bottom()) + 24)
	add_child(margin)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 26)
	margin.add_child(col)

	_title = _label(EventMiniGame.kind_name(_kind), 56, Color("#ffd166"), true)
	_blurb = _label(EventMiniGame.kind_blurb(_kind), 30, Color("#c8b6ff"))
	col.add_child(_title)
	col.add_child(_blurb)

	_stage = CenterContainer.new()
	_stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(_stage)

	_status = _label("", 34, Color("#eef0ff"))
	col.add_child(_status)

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------
func _start() -> void:
	match _kind:
		EventMiniGame.KIND_BEAT: _start_beat()
		EventMiniGame.KIND_PITCH: _start_pitch()
		_: _start_echo()

# --- tone ------------------------------------------------------------------
func _tone(freq: float, dur: float = 0.34, wave: String = "sine", vol: float = 0.32) -> void:
	if _tone_players.is_empty():
		return
	var wav := TourSfx.to_wav({"freq": freq, "freq_end": freq, "dur": dur, "wave": wave, "vol": vol})
	var p: AudioStreamPlayer = _tone_players[_tone_next % _tone_players.size()]
	_tone_next += 1
	p.stream = wav
	p.play()

func _pad_grid(count: int) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 22)
	grid.add_theme_constant_override("v_separation", 22)
	_pads.clear()
	for i in range(count):
		var b := _pad_button(i)
		_pads.append(b)
		grid.add_child(b)
	return grid

func _pad_button(pad: int) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(230, 190)
	var col := Color(EventMiniGame.PAD_COLORS[pad % EventMiniGame.PAD_COLORS.size()])
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(col.r, col.g, col.b, 0.9)
	sb.set_corner_radius_all(24)
	b.add_theme_stylebox_override("normal", sb)
	var pressed := sb.duplicate() as StyleBoxFlat
	pressed.bg_color = col.lightened(0.25)
	b.add_theme_stylebox_override("hover", pressed)
	b.add_theme_stylebox_override("pressed", pressed)
	return b

func _flash_pad(pad: int) -> void:
	if pad < 0 or pad >= _pads.size():
		return
	var b: Button = _pads[pad]
	# Flashier: a bright over-exposed pop + a springy scale punch from the centre.
	b.pivot_offset = b.size * 0.5
	b.modulate = Color(2.6, 2.6, 2.6)
	b.scale = Vector2(1.18, 1.18)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(b, "modulate", Color.WHITE, 0.34).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(b, "scale", Vector2.ONE, 0.42).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

# ---------------------------------------------------------------------------
# Kind 1: ECHO (melodic memory)
# ---------------------------------------------------------------------------
func _start_echo() -> void:
	var seed := int(_return_to) * 7919 + _kind * 31 + 101
	_echo_seq = EventMiniGame.echo_sequence(seed, ECHO_LENGTH, ROUND_PADS)
	_echo_input = []
	_echo_locked = true
	var grid := _pad_grid(ROUND_PADS)
	for i in range(_pads.size()):
		(_pads[i] as Button).pressed.connect(_on_echo_pad.bind(i))
	_stage.add_child(grid)
	_set_status("Get ready…")
	if is_inside_tree():
		await _countdown()
		_set_status("Listen…")
		_play_echo_sequence()

# A flashy 3 · 2 · 1 · GO! overlay (with a rising cue) before the pattern plays.
func _countdown() -> void:
	var lbl := _label("3", 170, Color("#ffd166"), true)
	lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
	lbl.add_theme_constant_override("shadow_offset_y", 6)
	add_child(lbl)
	var steps := ["3", "2", "1", "GO!"]
	var tones := [EventMiniGame.SCALE[0], EventMiniGame.SCALE[2], EventMiniGame.SCALE[4], EventMiniGame.SCALE[7]]
	var hues := [Color("#4cc9f0"), Color("#c8b6ff"), Color("#ff2d95"), Color("#80ffd1")]
	for i in range(steps.size()):
		var go := i == steps.size() - 1
		lbl.text = steps[i]
		lbl.add_theme_color_override("font_color", hues[i])
		lbl.pivot_offset = lbl.size * 0.5
		lbl.modulate = Color(1, 1, 1, 0)
		lbl.scale = Vector2(1.7, 1.7) if not go else Vector2(0.5, 0.5)
		_tone(tones[i], 0.5 if go else 0.18, "sine", 0.34 if go else 0.28)
		var tin := create_tween().set_parallel(true)
		tin.tween_property(lbl, "modulate", Color(1, 1, 1, 1), 0.15)
		tin.tween_property(lbl, "scale", Vector2.ONE, 0.30).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		await get_tree().create_timer(0.5).timeout
		var tout := create_tween()
		tout.tween_property(lbl, "modulate", Color(1, 1, 1, 0), 0.16)
		await get_tree().create_timer(0.18).timeout
	lbl.queue_free()

func _play_echo_sequence() -> void:
	_echo_locked = true
	for i in range(_echo_seq.size()):
		var pad := int(_echo_seq[i])
		await get_tree().create_timer(0.45).timeout
		_flash_pad(pad)
		_tone(EventMiniGame.pad_frequency(pad))
	await get_tree().create_timer(0.5).timeout
	_echo_locked = false
	_set_status("Your turn — repeat it!")

func _on_echo_pad(pad: int) -> void:
	if _echo_locked or _finished:
		return
	_flash_pad(pad)
	_tone(EventMiniGame.pad_frequency(pad))
	_echo_input.append(pad)
	# Wrong note ends the attempt early; a full correct echo wins.
	var correct := EventMiniGame.echo_correct_prefix(_echo_seq, _echo_input)
	if correct < _echo_input.size():
		_finish(EventMiniGame.echo_score(_echo_seq, _echo_input))
	elif _echo_input.size() >= _echo_seq.size():
		_finish(1.0)

# ---------------------------------------------------------------------------
# Kind 2: KEEP THE BEAT
# ---------------------------------------------------------------------------
func _start_beat() -> void:
	_beat_taps = []
	_beat_active = false
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 20)
	var tap := Button.new()
	tap.text = "TAP"
	tap.custom_minimum_size = Vector2(320, 320)
	var col := Color("#4cc9f0")
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(col.r, col.g, col.b, 0.9)
	sb.set_corner_radius_all(160)
	tap.add_theme_stylebox_override("normal", sb)
	tap.add_theme_stylebox_override("hover", sb)
	var pressed := sb.duplicate() as StyleBoxFlat
	pressed.bg_color = col.lightened(0.25)
	tap.add_theme_stylebox_override("pressed", pressed)
	tap.add_theme_font_size_override("font_size", 56)
	tap.add_theme_color_override("font_color", Color("#06202a"))
	tap.pressed.connect(_on_beat_tap)
	_pads = [tap]
	box.add_child(tap)
	_stage.add_child(box)
	_set_status("Get ready…")
	if is_inside_tree():
		_run_beat()

func _run_beat() -> void:
	await get_tree().create_timer(0.8).timeout
	_beat_active = true
	_beat_start_ms = float(Time.get_ticks_msec())
	_set_status("Tap on every beat!")
	for i in range(BEAT_COUNT):
		_pulse_beat()
		_tone(EventMiniGame.SCALE[0], 0.08, "square", 0.22)   # metronome tick
		await get_tree().create_timer(BEAT_INTERVAL_MS / 1000.0).timeout
	await get_tree().create_timer(0.3).timeout
	_beat_active = false
	var beats := EventMiniGame.beat_times(BEAT_COUNT, BEAT_INTERVAL_MS, 0.0)
	_finish(EventMiniGame.beat_score(beats, _beat_taps, BEAT_WINDOW_MS))

func _pulse_beat() -> void:
	if _pads.is_empty():
		return
	var b: Button = _pads[0]
	var tw := create_tween()
	b.scale = Vector2(1.12, 1.12)
	tw.tween_property(b, "scale", Vector2.ONE, BEAT_INTERVAL_MS / 1000.0 * 0.7)

func _on_beat_tap() -> void:
	if not _beat_active or _finished:
		return
	_beat_taps.append(float(Time.get_ticks_msec()) - _beat_start_ms)
	_tone(EventMiniGame.SCALE[4], 0.06, "sine", 0.2)

# ---------------------------------------------------------------------------
# Kind 3: PITCH MATCH
# ---------------------------------------------------------------------------
func _start_pitch() -> void:
	var seed := int(_return_to) * 104729 + _kind * 37 + 7
	_pitch_rounds = EventMiniGame.pitch_rounds(seed, PITCH_ROUNDS, 3)
	_pitch_index = 0
	_pitch_answers = []
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 20)
	var replay := _text_button("▶  Hear the note", Color("#ffd166"))
	replay.pressed.connect(_play_pitch_target)
	box.add_child(replay)
	var grid := _pad_grid(3)
	for i in range(_pads.size()):
		(_pads[i] as Button).pressed.connect(_on_pitch_pick.bind(i))
	box.add_child(grid)
	_stage.add_child(box)
	_show_pitch_round()

func _show_pitch_round() -> void:
	if _pitch_index >= _pitch_rounds.size():
		_finish(EventMiniGame.pitch_score(_pitch_rounds, _pitch_answers))
		return
	_set_status("Round %d / %d — which pad matches?" % [_pitch_index + 1, _pitch_rounds.size()])
	if is_inside_tree():
		_play_pitch_target()

func _play_pitch_target() -> void:
	if _pitch_index >= _pitch_rounds.size():
		return
	var rnd: Dictionary = _pitch_rounds[_pitch_index]
	var ans := int(rnd["answer"])
	var scale_idx := int((rnd["choices"] as Array)[ans])
	_tone(EventMiniGame.SCALE[scale_idx], 0.5)

func _on_pitch_pick(choice: int) -> void:
	if _finished or _pitch_index >= _pitch_rounds.size():
		return
	var rnd: Dictionary = _pitch_rounds[_pitch_index]
	var scale_idx := int((rnd["choices"] as Array)[choice])
	_tone(EventMiniGame.SCALE[scale_idx], 0.3)
	_pitch_answers.append(choice)
	_pitch_index += 1
	_show_pitch_round()

# ---------------------------------------------------------------------------
# Finish → reward → back to the board
# ---------------------------------------------------------------------------
func _finish(score: float) -> void:
	if _finished:
		return
	_finished = true
	var reward := EventMiniGame.reward(_kind, score)
	GameFlow.finish_board_event(reward)
	var pct := int(round(float(reward["score"]) * 100.0))
	var msg := "Score %d%%  ·  +%d 🪙" % [pct, int(reward["coins"])]
	if int(reward["dice"]) > 0:
		msg += "  ·  +%d 🎲" % int(reward["dice"])
	_set_status(msg)
	# clear the stage + offer Continue
	for c in _stage.get_children():
		c.queue_free()
	var cont := _text_button("Continue  ▸", Color("#80ffd1"))
	cont.pressed.connect(_on_continue)
	_stage.add_child(cont)
	_tone(EventMiniGame.SCALE[7] if score >= 0.5 else EventMiniGame.SCALE[0], 0.4, "saw", 0.3)

func _on_continue() -> void:
	GameFlow.to_state(_return_to)

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
func _set_status(msg: String) -> void:
	if _status != null:
		_status.text = msg

func _label(text: String, size: int, color: Color, bold := false) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

func _text_button(text: String, color: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(360, 108)
	b.add_theme_font_size_override("font_size", 36)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color.r, color.g, color.b, 0.9)
	sb.set_corner_radius_all(20)
	sb.set_content_margin_all(14)
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate() as StyleBoxFlat
	hover.bg_color = color.lightened(0.18)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.add_theme_color_override("font_color", Color("#15121f"))
	return b
