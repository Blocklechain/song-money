# ResultsScreen — the post-song results surface (SPEC §4 result screen, §2/§3
# brand). Shows final score, accuracy, grade (D→S + perfect-play designation),
# max combo, Perfect/Great/Good/Miss counts, a personal-best-comparison slot
# (local placeholder; real PB is Phase 3/4), Retry, Continue, and a Listen/Follow
# CTA slot. It READS the finished result from ResultsData (either an injected
# `pending` snapshot, or captured live from ScoreKeeper + the active Chart).
#
# This screen renders nothing of gameplay and holds no timing logic; it is a
# pure presentation of ResultsData. The UI is built in code so the single .tscn
# stays trivial and this script is the whole contract.
#
# Styling follows SPEC §3: deep midnight background, electric violet/cyan/magenta
# accents, bold type, tasteful (no excessive shake/flash).
extends Control

# A result the gameplay/flow agent may inject before swapping to this scene.
# When null, the screen captures the live result from the autoloads at _ready.
static var pending: ResultsData = null

# Local signals the flow/gameplay agent connects to drive navigation. (The
# SignalBus signal set is owned by the lead; results navigation stays local.)
signal retry_requested(data: ResultsData)
signal continue_requested(data: ResultsData)
signal listen_requested(data: ResultsData)
signal follow_requested(data: ResultsData)

# --- Brand palette (SPEC §3) ----------------------------------------------
const C_BG := Color("05060f")
const C_PANEL := Color(0.08, 0.09, 0.16, 0.85)
const C_VIOLET := Color("7c3aed")
const C_CYAN := Color("06b6d4")
const C_MAGENTA := Color("ec4899")
const C_WARM := Color("f59e0b")
const C_RED := Color("ef4444")
const C_TEXT := Color("eef0ff")
const C_MUTED := Color("8b8fb0")

var data: ResultsData

# Phase-4 (SPEC §16): an optional slot for the server-authoritative leaderboard
# placement card, mounted after a ranked submission resolves. Populated by
# `show_ranked_placement`; stays empty for a casual/unranked play.
var _ranked_slot: VBoxContainer = null
var _ranked_card: Control = null

func _ready() -> void:
	data = pending if pending != null else ResultsData.capture()
	pending = null  # consume so a later attempt re-captures.
	_build_ui()

# ===========================================================================
# UI construction
# ===========================================================================
func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)

	var bg := ColorRect.new()
	bg.color = C_BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 72)
	margin.add_theme_constant_override("margin_right", 72)
	margin.add_theme_constant_override("margin_top", 96 + int(SmSafeArea.top()))
	margin.add_theme_constant_override("margin_bottom", 96)
	add_child(margin)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_BEGIN
	col.add_theme_constant_override("separation", 28)
	margin.add_child(col)

	_add_header(col)
	_add_grade_block(col)
	_add_score_block(col)
	_add_counts_block(col)
	_add_personal_best_block(col)
	# Phase-4 leaderboard-placement slot (SPEC §16): empty until a ranked submission
	# resolves, then filled with the authoritative ResultPlacementCard.
	_ranked_slot = VBoxContainer.new()
	_ranked_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(_ranked_slot)
	_add_cta_block(col)
	col.add_child(_spacer(1))  # push action bar down
	_add_action_bar(col)

# "RESULTS" eyebrow + song title/artist + difficulty chip.
func _add_header(col: VBoxContainer) -> void:
	col.add_child(_label("RESULTS", 34, C_CYAN, HORIZONTAL_ALIGNMENT_CENTER, true))
	col.add_child(_label(data.song_title, 60, C_TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	var sub := data.song_artist if not data.song_artist.is_empty() else "song.money"
	col.add_child(_label(sub, 32, C_MUTED, HORIZONTAL_ALIGNMENT_CENTER))

	var chip_row := HBoxContainer.new()
	chip_row.alignment = BoxContainer.ALIGNMENT_CENTER
	chip_row.add_theme_constant_override("separation", 16)
	col.add_child(chip_row)
	chip_row.add_child(_chip(Difficulty.label(data.difficulty), _difficulty_color(data.difficulty)))
	if data.perfect_play:
		chip_row.add_child(_chip("PERFECT PLAY", C_CYAN))
	elif data.full_combo:
		chip_row.add_child(_chip("FULL COMBO", C_VIOLET))

# Big grade letter, color-coded, with a subtle glow panel.
func _add_grade_block(col: VBoxContainer) -> void:
	var panel := _panel()
	col.add_child(panel)
	var grade_label := _label(data.grade, 200, _grade_color(data.grade), HORIZONTAL_ALIGNMENT_CENTER, true)
	panel.add_child(grade_label)

# Score + accuracy + max combo.
func _add_score_block(col: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 48)
	col.add_child(row)
	row.add_child(_stat("SCORE", data.score_text(), C_TEXT))
	row.add_child(_stat("ACCURACY", data.accuracy_text(), C_CYAN))
	row.add_child(_stat("MAX COMBO", "x%d" % data.max_combo, C_VIOLET))

# Perfect / Great / Good / Miss tallies.
func _add_counts_block(col: VBoxContainer) -> void:
	var panel := _panel()
	col.add_child(panel)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 40)
	grid.add_theme_constant_override("v_separation", 8)
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	panel.add_child(grid)
	_count_cell(grid, "PERFECT", int(data.counts.get("perfect", 0)), C_CYAN)
	_count_cell(grid, "GREAT", int(data.counts.get("great", 0)), C_VIOLET)
	_count_cell(grid, "GOOD", int(data.counts.get("good", 0)), C_MAGENTA)
	_count_cell(grid, "MISS", int(data.counts.get("miss", 0)), C_RED)

# Personal-best comparison SLOT (local placeholder; real PB Phase 3/4).
func _add_personal_best_block(col: VBoxContainer) -> void:
	var panel := _panel()
	col.add_child(panel)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 6)
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_child(inner)

	var head := HBoxContainer.new()
	head.alignment = BoxContainer.ALIGNMENT_CENTER
	head.add_theme_constant_override("separation", 16)
	inner.add_child(head)
	head.add_child(_label("PERSONAL BEST", 28, C_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	if data.is_new_best:
		head.add_child(_chip("NEW BEST", C_WARM))

	inner.add_child(_label(data.previous_best_text(), 44, C_TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	var delta_color := C_WARM if data.is_new_best else C_MUTED
	inner.add_child(_label(data.pb_delta_text(), 28, delta_color, HORIZONTAL_ALIGNMENT_CENTER))
	# Leaderboard position + XP/stars are server-backed; reserved for Phase 3/4.

# Listen / Follow CTA slot (SPEC §4). Links come from the catalog in Phase 3;
# the buttons are present now and emit intent signals.
func _add_cta_block(col: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 24)
	col.add_child(row)
	row.add_child(_button("♪  Listen", C_CYAN, false, func(): listen_requested.emit(data)))
	row.add_child(_button("+  Follow Artist", C_MAGENTA, false, func(): follow_requested.emit(data)))

# Retry + Continue.
func _add_action_bar(col: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 32)
	col.add_child(row)
	row.add_child(_button("Retry", C_VIOLET, true, _on_retry))
	row.add_child(_button("Continue", C_CYAN, true, _on_continue))

# ===========================================================================
# Phase-4 ranked placement (SPEC §16)
# ===========================================================================
# Mount the AUTHORITATIVE server placement (score + rank + accepted/flagged) into
# the results screen after a ranked submission resolves. `result` is a
# ScoreDTO.SubmissionResult. Safe to call before/after _ready: builds the slot
# lazily if the UI is not up yet. A flagged/suspicious result is shown honestly
# ("under review"), never a fabricated rank — the card decides (SPEC §16).
func show_ranked_placement(result, song_title: String = "") -> void:
	if result == null:
		return
	if _ranked_slot == null:
		# UI not built yet (e.g. injected before _ready) — build it now so the
		# placement always has a home.
		_build_ui()
	if _ranked_slot == null:
		return
	for child in _ranked_slot.get_children():
		child.queue_free()
	var card := ResultPlacementCard.new()
	var song_id := data.song_id if data != null else ""
	var title := song_title if song_title != "" else (data.song_title if data != null else "")
	card.bind_submission(result, song_id, title)
	_ranked_slot.add_child(card)
	_ranked_card = card

# The mounted placement card (null until a ranked result is applied). Test hook.
func ranked_card() -> Control:
	return _ranked_card

# ===========================================================================
# Actions
# ===========================================================================
func _on_retry() -> void:
	retry_requested.emit(data)
	# Best-effort direct navigation if the flow machine is present and nobody
	# else handled it; the gameplay agent owns the authoritative re-entry.
	var gf := get_node_or_null("/root/GameFlow")
	if gf != null and retry_requested.get_connections().is_empty():
		gf.to_state(gf.State.PLAYING)

func _on_continue() -> void:
	continue_requested.emit(data)
	var gf := get_node_or_null("/root/GameFlow")
	if gf != null and continue_requested.get_connections().is_empty():
		gf.to_state(gf.State.SONG_SELECT)

# ===========================================================================
# Small widget factories (kept local; SPEC §3 styling)
# ===========================================================================
func _label(text: String, size: int, color: Color, align := HORIZONTAL_ALIGNMENT_LEFT, bold := false) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if bold:
		l.add_theme_constant_override("outline_size", 0)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l

func _stat(caption: String, value: String, color: Color) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.add_child(_label(value, 52, color, HORIZONTAL_ALIGNMENT_CENTER, true))
	v.add_child(_label(caption, 24, C_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	return v

func _count_cell(grid: GridContainer, caption: String, value: int, color: Color) -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.add_child(_label(str(value), 48, color, HORIZONTAL_ALIGNMENT_CENTER, true))
	v.add_child(_label(caption, 22, C_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	grid.add_child(v)

func _chip(text: String, color: Color) -> PanelContainer:
	var pc := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color.r, color.g, color.b, 0.16)
	sb.border_color = color
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(18)
	sb.content_margin_left = 20
	sb.content_margin_right = 20
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	pc.add_theme_stylebox_override("panel", sb)
	pc.add_child(_label(text, 26, color, HORIZONTAL_ALIGNMENT_CENTER, true))
	return pc

func _panel() -> PanelContainer:
	var pc := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = C_PANEL
	sb.border_color = Color(C_VIOLET.r, C_VIOLET.g, C_VIOLET.b, 0.35)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(24)
	sb.set_content_margin_all(28)
	pc.add_theme_stylebox_override("panel", sb)
	return pc

func _button(text: String, color: Color, filled: bool, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(260, 92)
	b.add_theme_font_size_override("font_size", 34)
	var normal := StyleBoxFlat.new()
	normal.set_corner_radius_all(22)
	normal.set_content_margin_all(16)
	if filled:
		normal.bg_color = Color(color.r, color.g, color.b, 0.9)
		b.add_theme_color_override("font_color", C_BG)
	else:
		normal.bg_color = Color(color.r, color.g, color.b, 0.12)
		normal.border_color = color
		normal.set_border_width_all(2)
		b.add_theme_color_override("font_color", color)
	b.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(color.r, color.g, color.b, 1.0 if filled else 0.22)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.pressed.connect(on_press)
	return b

func _spacer(stretch: int) -> Control:
	var c := Control.new()
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c.size_flags_stretch_ratio = float(stretch)
	return c

func _grade_color(grade: String) -> Color:
	match grade:
		"S": return C_CYAN
		"A": return C_VIOLET
		"B": return C_MAGENTA
		"C": return C_WARM
		_: return C_MUTED

func _difficulty_color(difficulty: String) -> Color:
	match difficulty:
		Difficulty.EASY: return C_CYAN
		Difficulty.MEDIUM: return C_VIOLET
		Difficulty.HARD: return C_MAGENTA
		_: return C_MUTED
