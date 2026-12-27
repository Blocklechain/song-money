# LeaderboardScreen (State.LEADERBOARD) — the in-game ranked board (SPEC §2A,
# §16, §21 Phase-4). Shows GLOBAL / PER-SONG / PER-DIFFICULTY rankings read from
# the `LeaderboardService` facade (which talks to the API, or the labelled
# OFFLINE/FIXTURE backend — so the board renders headless/offline).
#
# The displayed score is the SERVER-RECOMPUTED, server-ranked score; the client
# never ranks itself (SPEC §16). Flagged/removed entries are hidden server-side —
# this screen simply renders the rows it is handed. When the data came from a
# bundled fixture it is labelled honestly ("sample data") rather than passed off
# as a live board.
#
# Scope handoff: the navigating screen sets GameFlow.pending_leaderboard_scope
# ("global"|"song"|"difficulty") and (for song/difficulty) GameFlow.pending_song_id
# + GameFlow.pending_difficulty, then to_state(LEADERBOARD). Tapping a row opens
# that player's profile (pending_profile_handle → PLAYER_PROFILE).
#
# Paged (SPEC §20): an opaque cursor drives "Load more" + near-bottom auto-load.
# Styled to SPEC §2/§3: deep-midnight bg, electric violet/cyan/magenta accents.
extends Control

const _SCOPES := [
	["Global", LeaderboardDTO.SCOPE_GLOBAL],
	["This Song", LeaderboardDTO.SCOPE_SONG],
	["By Difficulty", LeaderboardDTO.SCOPE_DIFFICULTY],
]
const _DIFFS := [
	["Easy", Difficulty.EASY],
	["Medium", Difficulty.MEDIUM],
	["Hard", Difficulty.HARD],
]
const _PAGE_LIMIT := 50

var _boards: LeaderboardService = null

# UI nodes.
var _scope_bar: HBoxContainer = null
var _scope_buttons: Array = []       # Array[Button], indexed with _SCOPES
var _difficulty_bar: HBoxContainer = null
var _difficulty_buttons: Array = []  # Array[Button], indexed with _DIFFS
var _rows: VBoxContainer = null
var _scroll: ScrollContainer = null
var _status: Label = null
var _source_label: Label = null
var _load_more_btn: Button = null
var _built: bool = false

# Query / paging state.
var _scope: String = LeaderboardDTO.SCOPE_GLOBAL
var _song_id: String = ""
var _difficulty: String = Difficulty.HARD
var _page = null                    # LeaderboardDTO.Page (last fetched head page)
var _entries: Array = []            # Array[LeaderboardDTO.Entry] currently shown
var _loading: bool = false
var _last_source: int = ApiResult.Source.NETWORK

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	# Honour the nav handoff (mirrors catalog/song-detail reading pending_*).
	_scope = _valid_scope(GameFlow.pending_leaderboard_scope)
	_song_id = GameFlow.pending_song_id
	if Difficulty.is_valid(GameFlow.pending_difficulty):
		_difficulty = GameFlow.pending_difficulty
	_build()
	await reload()

# ---------------------------------------------------------------------------
# Query assembly (SPEC §16 scope rules — delegated to the DTO builder)
# ---------------------------------------------------------------------------
func current_opts() -> Dictionary:
	var opts := {"scope": _scope, "limit": _PAGE_LIMIT}
	if _scope == LeaderboardDTO.SCOPE_SONG or _scope == LeaderboardDTO.SCOPE_DIFFICULTY:
		if _song_id != "":
			opts["song_id"] = _song_id
	if _scope == LeaderboardDTO.SCOPE_DIFFICULTY:
		opts["difficulty"] = _difficulty
	return opts

# ---------------------------------------------------------------------------
# Data load / paging
# ---------------------------------------------------------------------------
# First page (or re-query after a scope/difficulty change): resets the list.
func reload() -> void:
	_ensure_built()
	if _loading:
		return
	# Song/difficulty scopes need a song to rank within; without one, say so
	# honestly rather than fetch an incomplete query.
	if (_scope == LeaderboardDTO.SCOPE_SONG or _scope == LeaderboardDTO.SCOPE_DIFFICULTY) and _song_id == "":
		_clear_rows()
		_entries.clear()
		_set_more(null)
		_status.text = "Pick a song to see its ranking."
		_status.visible = true
		_source_label.visible = false
		return
	_loading = true
	_status.text = "Loading rankings…"
	_status.visible = true
	var page = await _boards.fetch(current_opts())
	_last_source = _boards.last_source()
	_loading = false
	bind_page(page, true)

# Append the next page using the stored cursor (SPEC §20 pagination).
func load_more() -> void:
	_ensure_built()
	if _loading or _page == null or not _page.has_more():
		return
	_loading = true
	var page = await _boards.fetch_next(_page, current_opts())
	if page != null:
		_last_source = _boards.last_source()
	_loading = false
	bind_page(page, false)

# Render a LeaderboardDTO.Page. `replace` clears the list first (new query);
# otherwise the page is appended. PUBLIC so the headless smoke test can bind a
# fixture/synthetic page without a live socket.
func bind_page(page, replace: bool = true) -> void:
	_ensure_built()
	if replace:
		_clear_rows()
		_entries.clear()
	if page == null:
		if _entries.is_empty():
			_status.text = "Couldn't reach the leaderboard. Check your connection."
			_status.visible = true
		_set_more(null)
		_refresh_source_label()
		return
	_page = page
	for entry in page.entries:
		_entries.append(entry)
		var row := _make_row(_entries.size(), entry)
		_rows.add_child(row)
	if _entries.is_empty():
		_status.text = "No ranked scores yet. Be the first!"
		_status.visible = true
	else:
		_status.visible = false
	_set_more(page)
	_refresh_source_label()

# ---------------------------------------------------------------------------
# Scope / difficulty control (drive the tabs; tests + deep-links use them)
# ---------------------------------------------------------------------------
func set_scope(scope: String) -> void:
	_ensure_built()
	_scope = _valid_scope(scope)
	_sync_scope_ui()

func set_song(song_id: String) -> void:
	_song_id = song_id

func set_difficulty(difficulty: String) -> void:
	_ensure_built()
	if Difficulty.is_valid(difficulty):
		_difficulty = difficulty
		_sync_scope_ui()

# --- inspection helpers (tests + UI) ---------------------------------------
func scope() -> String:
	return _scope

func shown_count() -> int:
	return _entries.size()

func shown_handles() -> Array:
	var out: Array = []
	for e in _entries:
		out.append(e.handle)
	return out

func has_more() -> bool:
	return _page != null and _page.has_more()

func is_loading() -> bool:
	return _loading

func last_source() -> int:
	return _last_source

func is_fixture() -> bool:
	return _last_source == ApiResult.Source.FIXTURE

# ---------------------------------------------------------------------------
# Row tap → player profile
# ---------------------------------------------------------------------------
func open_profile(handle: String) -> void:
	if handle == "":
		return
	GameFlow.pending_profile_handle = handle
	GameFlow.to_state(GameFlow.State.PLAYER_PROFILE)

# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------
func _valid_scope(scope: String) -> String:
	for entry in _SCOPES:
		if entry[1] == scope:
			return scope
	return LeaderboardDTO.SCOPE_GLOBAL

func _set_more(page) -> void:
	if _load_more_btn != null:
		_load_more_btn.visible = page != null and page.has_more()

func _clear_rows() -> void:
	for c in _rows.get_children():
		_rows.remove_child(c)
		c.free()

func _refresh_source_label() -> void:
	if _source_label == null:
		return
	if _last_source == ApiResult.Source.FIXTURE:
		_source_label.text = "Sample data (offline) — live rankings need a connection."
		_source_label.visible = true
	else:
		_source_label.visible = false

func _sync_scope_ui() -> void:
	for i in _scope_buttons.size():
		_scope_buttons[i].button_pressed = (_SCOPES[i][1] == _scope)
	if _difficulty_bar != null:
		_difficulty_bar.visible = (_scope == LeaderboardDTO.SCOPE_DIFFICULTY)
	for i in _difficulty_buttons.size():
		_difficulty_buttons[i].button_pressed = (_DIFFS[i][1] == _difficulty)

func _on_scope_pressed(scope: String) -> void:
	set_scope(scope)
	await reload()

func _on_difficulty_pressed(difficulty: String) -> void:
	set_difficulty(difficulty)
	await reload()

func _on_scrolled(_value: float) -> void:
	if not has_more() or _loading or _scroll == null:
		return
	var bar := _scroll.get_v_scroll_bar()
	if bar == null:
		return
	var threshold: float = bar.max_value - _scroll.size.y * 1.5
	if bar.value >= threshold:
		await load_more()

func _ensure_built() -> void:
	if _boards == null:
		_boards = LeaderboardService.new()
	if not _built:
		_build()

# ---------------------------------------------------------------------------
# UI construction (SPEC §2/§3; built in code so the .tscn stays trivial)
# ---------------------------------------------------------------------------
func _build() -> void:
	if _built:
		return
	_built = true

	var bg := ColorRect.new()
	bg.color = SmTheme.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 48)
	margin.add_theme_constant_override("margin_right", 48)
	margin.add_theme_constant_override("margin_top", 64 + int(SmSafeArea.top()))
	margin.add_theme_constant_override("margin_bottom", 64)
	add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 18)
	margin.add_child(col)

	# Header: back + title.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	col.add_child(header)
	var back_btn := SmTheme.make_button("‹ Back", SmTheme.MUTED)
	back_btn.pressed.connect(_on_back)
	header.add_child(back_btn)
	var title := SmTheme.make_label("LEADERBOARD", SmTheme.SIZE_TITLE, SmTheme.CYAN)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.add_child(title)
	# Spacer the width of the back button keeps the title visually centred.
	var ghost := SmTheme.make_button("‹ Back", SmTheme.MUTED)
	ghost.disabled = true
	ghost.modulate = Color(0, 0, 0, 0)
	header.add_child(ghost)

	# Scope tabs (Global / Song / Difficulty).
	_scope_bar = HBoxContainer.new()
	_scope_bar.add_theme_constant_override("separation", 12)
	_scope_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(_scope_bar)
	_scope_buttons.clear()
	for entry in _SCOPES:
		var b := SmTheme.make_button(entry[0], SmTheme.VIOLET)
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var scope_value: String = entry[1]
		b.pressed.connect(func(): await _on_scope_pressed(scope_value))
		_scope_bar.add_child(b)
		_scope_buttons.append(b)

	# Difficulty sub-tabs (only for the difficulty scope).
	_difficulty_bar = HBoxContainer.new()
	_difficulty_bar.add_theme_constant_override("separation", 12)
	_difficulty_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(_difficulty_bar)
	_difficulty_buttons.clear()
	for entry in _DIFFS:
		var b := SmTheme.make_button(entry[0], SmTheme.MAGENTA)
		b.toggle_mode = true
		var diff_value: String = entry[1]
		b.pressed.connect(func(): await _on_difficulty_pressed(diff_value))
		_difficulty_bar.add_child(b)
		_difficulty_buttons.append(b)

	# Column headings for the ranking rows.
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	col.add_child(head)
	_add_head_cell(head, "#", 0.12, HORIZONTAL_ALIGNMENT_CENTER)
	_add_head_cell(head, "PLAYER", 0.44, HORIZONTAL_ALIGNMENT_LEFT)
	_add_head_cell(head, "SCORE", 0.26, HORIZONTAL_ALIGNMENT_RIGHT)
	_add_head_cell(head, "ACC", 0.18, HORIZONTAL_ALIGNMENT_RIGHT)

	_status = SmTheme.make_label("Loading rankings…", SmTheme.SIZE_BODY, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(_status)
	_source_label = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.AMBER, HORIZONTAL_ALIGNMENT_CENTER)
	_source_label.visible = false
	col.add_child(_source_label)

	# Scrollable ranking list (SPEC §20 pagination).
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(_scroll)
	var scroll_col := VBoxContainer.new()
	scroll_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll_col.add_theme_constant_override("separation", 10)
	_scroll.add_child(scroll_col)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 10)
	scroll_col.add_child(_rows)

	_load_more_btn = SmTheme.make_button("Load more", SmTheme.CYAN)
	_load_more_btn.visible = false
	_load_more_btn.pressed.connect(func(): await load_more())
	scroll_col.add_child(_load_more_btn)

	var sb := _scroll.get_v_scroll_bar()
	if sb != null:
		sb.value_changed.connect(_on_scrolled)

	_sync_scope_ui()

func _add_head_cell(row: HBoxContainer, text: String, ratio: float, align: int) -> void:
	var l := SmTheme.make_label(text, SmTheme.SIZE_SMALL, SmTheme.MUTED, align)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_stretch_ratio = ratio
	row.add_child(l)

# One ranking row — a tappable button styled as a glass panel. rank is the
# 1-based display position; the server's own rank is on the entry too (used when
# present so paged offsets stay correct).
func _make_row(display_index: int, entry) -> Button:
	var rank: int = entry.rank if entry.rank > 0 else display_index
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(0, 92)
	btn.focus_mode = Control.FOCUS_NONE
	var accent := _rank_accent(rank)
	var sb := SmTheme.panel_style(accent, 18, 16)
	btn.add_theme_stylebox_override("normal", sb)
	var hover := SmTheme.panel_style(accent, 18, 16)
	hover.bg_color = Color(accent.r, accent.g, accent.b, 0.18)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", hover)
	var handle: String = entry.handle
	btn.pressed.connect(func(): open_profile(handle))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(row)

	# Rank.
	var rank_lbl := SmTheme.make_label(ShareFormatter.rank_label(rank), SmTheme.SIZE_HEADING, accent, HORIZONTAL_ALIGNMENT_CENTER)
	rank_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rank_lbl.size_flags_stretch_ratio = 0.12
	rank_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(rank_lbl)

	# Player handle + context line (song/difficulty + badges).
	var who := VBoxContainer.new()
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.size_flags_stretch_ratio = 0.44
	who.add_theme_constant_override("separation", 2)
	who.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(who)
	var name_lbl := SmTheme.make_label(entry.handle, SmTheme.SIZE_BODY, SmTheme.TEXT)
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	who.add_child(name_lbl)
	var ctx := _row_context(entry)
	if ctx != "":
		var ctx_lbl := SmTheme.make_label(ctx, SmTheme.SIZE_SMALL, SmTheme.MUTED)
		ctx_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		who.add_child(ctx_lbl)

	# Score (+ grade chip).
	var score_box := VBoxContainer.new()
	score_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	score_box.size_flags_stretch_ratio = 0.26
	score_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(score_box)
	var score_lbl := SmTheme.make_label(ShareFormatter.group_thousands(entry.score), SmTheme.SIZE_BODY, SmTheme.TEXT, HORIZONTAL_ALIGNMENT_RIGHT)
	score_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	score_box.add_child(score_lbl)
	var grade_lbl := SmTheme.make_label(entry.grade, SmTheme.SIZE_SMALL, _grade_color(entry.grade), HORIZONTAL_ALIGNMENT_RIGHT)
	grade_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	score_box.add_child(grade_lbl)

	# Accuracy.
	var acc_lbl := SmTheme.make_label(ShareFormatter.accuracy_text(entry.accuracy), SmTheme.SIZE_LABEL, SmTheme.CYAN, HORIZONTAL_ALIGNMENT_RIGHT)
	acc_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	acc_lbl.size_flags_stretch_ratio = 0.18
	acc_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(acc_lbl)
	return btn

# Secondary line under a handle: on global/song scopes names the song; everywhere
# it appends FC/PP badges the server flagged.
func _row_context(entry) -> String:
	var parts: Array = []
	if entry.song_title != "":
		var s: String = entry.song_title
		if entry.difficulty != "":
			s += " · " + Difficulty.label(entry.difficulty)
		parts.append(s)
	elif entry.difficulty != "":
		parts.append(Difficulty.label(entry.difficulty))
	if entry.perfect_play:
		parts.append("PERFECT")
	elif entry.full_combo:
		parts.append("FC")
	if "x%d" % entry.max_combo != "x0":
		parts.append("x%d" % entry.max_combo)
	return "   ".join(parts)

func _rank_accent(rank: int) -> Color:
	match rank:
		1: return SmTheme.AMBER
		2: return SmTheme.CYAN
		3: return SmTheme.MAGENTA
		_: return SmTheme.VIOLET

func _grade_color(grade: String) -> Color:
	match grade:
		"S": return SmTheme.CYAN
		"A": return SmTheme.VIOLET
		"B": return SmTheme.MAGENTA
		"C": return SmTheme.AMBER
		_: return SmTheme.MUTED

func _on_back() -> void:
	# Return to where the player came from: a song-scoped board came from the song
	# detail; a global board came from discovery.
	if _scope == LeaderboardDTO.SCOPE_GLOBAL:
		GameFlow.to_state(GameFlow.State.WORLD_BOARD)
	else:
		GameFlow.to_state(GameFlow.State.SONG_DETAIL)
