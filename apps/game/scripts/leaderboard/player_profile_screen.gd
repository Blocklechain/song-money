# PlayerProfileScreen (State.PLAYER_PROFILE) — a public player profile (SPEC §2A,
# §9, §21 Phase-4). Reads `GameFlow.pending_profile_handle` and loads the profile
# via `LeaderboardService.fetch_player` (API, or the labelled OFFLINE/FIXTURE
# backend — so it renders headless/offline).
#
# Shows the aggregate stats the server computed (level, rank tier, XP, stars,
# plays, full-combos, perfect-plays, average accuracy, best grade) and the
# player's best ranked entries per chart. Stats are server-authoritative; the
# client only presents them. Tapping a best-entry opens that song's board.
#
# Styled to SPEC §2/§3: deep-midnight bg, electric violet/cyan/magenta accents.
extends Control

const ReportDialogScene := preload("res://scenes/moderation/report_dialog.tscn")
const BlockConfirmScene := preload("res://scenes/moderation/block_confirm.tscn")

var _boards: LeaderboardService = null

# UI nodes.
var _title: Label = null
var _status: Label = null
var _source_label: Label = null
var _stats_grid: GridContainer = null
var _bests: VBoxContainer = null
# UGC safety affordances (SPEC §15 / Apple Guideline 1.2): report/block the
# viewed user. Shown only for another user's profile, never your own.
var _report_btn: Button = null
var _block_btn: Button = null
var _report_dialog = null    # ReportDialog overlay
var _block_dialog = null     # BlockConfirmDialog overlay
var _built: bool = false

var _profile = null                 # LeaderboardDTO.PlayerProfile
var _handle: String = ""
var _loading: bool = false
var _last_source: int = ApiResult.Source.NETWORK

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()
	var handle := GameFlow.pending_profile_handle
	if handle != "":
		await load_profile(handle)

# ---------------------------------------------------------------------------
# Data load
# ---------------------------------------------------------------------------
func load_profile(handle: String) -> void:
	_ensure_built()
	if _loading or handle == "":
		return
	_handle = handle
	_loading = true
	_title.text = "@" + handle
	_status.text = "Loading profile…"
	_status.visible = true
	var profile = await _boards.fetch_player(handle)
	_last_source = _boards.last_source()
	_loading = false
	bind_profile(profile)

# Render a LeaderboardDTO.PlayerProfile. PUBLIC so the headless smoke test can
# bind a fixture/synthetic profile without a live socket.
func bind_profile(profile) -> void:
	_ensure_built()
	_profile = profile
	if profile == null:
		_status.text = "Couldn't load this player's profile."
		_status.visible = true
		_source_label.visible = false
		_refresh_safety_actions()
		return
	_status.visible = false
	_title.text = "@" + profile.handle
	_render_stats(profile.stats)
	_render_bests(profile.best_entries)
	_refresh_source_label()
	_refresh_safety_actions()

# --- inspection helpers (tests + UI) ---------------------------------------
func handle() -> String:
	return _handle

func best_count() -> int:
	if _profile == null:
		return 0
	return _profile.best_entries.size()

func is_loading() -> bool:
	return _loading

func last_source() -> int:
	return _last_source

func is_fixture() -> bool:
	return _last_source == ApiResult.Source.FIXTURE

# ---------------------------------------------------------------------------
# Rendering
# ---------------------------------------------------------------------------
func _render_stats(stats) -> void:
	for c in _stats_grid.get_children():
		_stats_grid.remove_child(c)
		c.free()
	if stats == null:
		return
	_stat_cell("LEVEL", str(stats.level), SmTheme.CYAN)
	_stat_cell("RANK", stats.rank_tier.capitalize(), SmTheme.VIOLET)
	_stat_cell("STARS", ShareFormatter.group_thousands(stats.stars), SmTheme.AMBER)
	_stat_cell("XP", ShareFormatter.group_thousands(stats.xp), SmTheme.MAGENTA)
	_stat_cell("PLAYS", str(stats.total_plays), SmTheme.TEXT)
	_stat_cell("RANKED", str(stats.ranked_submissions), SmTheme.TEXT)
	_stat_cell("FULL COMBOS", str(stats.full_combos), SmTheme.VIOLET)
	_stat_cell("PERFECTS", str(stats.perfect_plays), SmTheme.CYAN)
	var acc := ShareFormatter.accuracy_text(stats.avg_accuracy) if stats.has_avg_accuracy else "—"
	_stat_cell("AVG ACC", acc, SmTheme.CYAN)
	var best_grade: String = stats.best_grade if stats.best_grade != "" else "—"
	_stat_cell("BEST GRADE", best_grade, _grade_color(stats.best_grade))

func _render_bests(best_entries: Array) -> void:
	for c in _bests.get_children():
		_bests.remove_child(c)
		c.free()
	if best_entries.is_empty():
		_bests.add_child(SmTheme.make_label("No ranked scores yet.", SmTheme.SIZE_BODY, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER))
		return
	for entry in best_entries:
		_bests.add_child(_make_best_row(entry))

func _make_best_row(entry) -> Button:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(0, 88)
	btn.focus_mode = Control.FOCUS_NONE
	var accent := _grade_color(entry.grade)
	var sb := SmTheme.panel_style(accent, 18, 16)
	btn.add_theme_stylebox_override("normal", sb)
	var hover := SmTheme.panel_style(accent, 18, 16)
	hover.bg_color = Color(accent.r, accent.g, accent.b, 0.18)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", hover)
	var song_id: String = entry.song_id
	btn.pressed.connect(func(): _open_song_board(song_id))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(row)

	var who := VBoxContainer.new()
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.add_theme_constant_override("separation", 2)
	who.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(who)
	var title_lbl := SmTheme.make_label(entry.song_title, SmTheme.SIZE_BODY, SmTheme.TEXT)
	title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	who.add_child(title_lbl)
	var sub := Difficulty.label(entry.difficulty)
	if entry.has_rank and entry.rank > 0:
		sub += "   #%d" % entry.rank
	if entry.perfect_play:
		sub += "   PERFECT"
	elif entry.full_combo:
		sub += "   FC"
	var sub_lbl := SmTheme.make_label(sub, SmTheme.SIZE_SMALL, SmTheme.MUTED)
	sub_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	who.add_child(sub_lbl)

	var score_box := VBoxContainer.new()
	score_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(score_box)
	var score_lbl := SmTheme.make_label(ShareFormatter.group_thousands(entry.score), SmTheme.SIZE_BODY, SmTheme.TEXT, HORIZONTAL_ALIGNMENT_RIGHT)
	score_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	score_box.add_child(score_lbl)
	var meta := "%s · %s" % [entry.grade, ShareFormatter.accuracy_text(entry.accuracy)]
	var meta_lbl := SmTheme.make_label(meta, SmTheme.SIZE_SMALL, accent, HORIZONTAL_ALIGNMENT_RIGHT)
	meta_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	score_box.add_child(meta_lbl)
	return btn

func _open_song_board(song_id: String) -> void:
	if song_id == "":
		return
	GameFlow.pending_song_id = song_id
	GameFlow.pending_leaderboard_scope = LeaderboardDTO.SCOPE_SONG
	GameFlow.to_state(GameFlow.State.LEADERBOARD)

# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------
func _refresh_source_label() -> void:
	if _source_label == null:
		return
	if _last_source == ApiResult.Source.FIXTURE:
		_source_label.text = "Sample data (offline)."
		_source_label.visible = true
	else:
		_source_label.visible = false

func _ensure_built() -> void:
	if _boards == null:
		_boards = LeaderboardService.new()
	if not _built:
		_build()

func _stat_cell(caption: String, value: String, color: Color) -> void:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", SmTheme.panel_style(SmTheme.VIOLET, 16, 16))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	pc.add_child(v)
	v.add_child(SmTheme.make_label(value, SmTheme.SIZE_HEADING, color, HORIZONTAL_ALIGNMENT_CENTER))
	v.add_child(SmTheme.make_label(caption, SmTheme.SIZE_SMALL, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	_stats_grid.add_child(pc)

func _grade_color(grade: String) -> Color:
	match grade:
		"S": return SmTheme.CYAN
		"A": return SmTheme.VIOLET
		"B": return SmTheme.MAGENTA
		"C": return SmTheme.AMBER
		_: return SmTheme.MUTED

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

	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	margin.add_child(scroll)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 20)
	scroll.add_child(col)

	# Header: back + handle.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	col.add_child(header)
	var back_btn := SmTheme.make_button("‹ Back", SmTheme.MUTED)
	back_btn.pressed.connect(func(): GameFlow.to_state(GameFlow.State.LEADERBOARD))
	header.add_child(back_btn)
	_title = SmTheme.make_label("Player", SmTheme.SIZE_TITLE, SmTheme.CYAN)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title)

	# UGC safety actions (SPEC §15 / Apple Guideline 1.2) — report or block the
	# viewed user. Hidden until a (non-self) profile is bound.
	_report_btn = SmTheme.make_button("Report", SmTheme.MAGENTA)
	_report_btn.visible = false
	_report_btn.pressed.connect(report_user)
	header.add_child(_report_btn)
	_block_btn = SmTheme.make_button("Block", SmTheme.MAGENTA)
	_block_btn.visible = false
	_block_btn.pressed.connect(block_viewed_user)
	header.add_child(_block_btn)

	col.add_child(SmTheme.make_label("PLAYER PROFILE", SmTheme.SIZE_LABEL, SmTheme.MUTED))

	_status = SmTheme.make_label("Loading profile…", SmTheme.SIZE_BODY, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(_status)
	_source_label = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.AMBER, HORIZONTAL_ALIGNMENT_CENTER)
	_source_label.visible = false
	col.add_child(_source_label)

	# Stats grid (two columns on a phone).
	_stats_grid = GridContainer.new()
	_stats_grid.columns = 2
	_stats_grid.add_theme_constant_override("h_separation", 16)
	_stats_grid.add_theme_constant_override("v_separation", 16)
	_stats_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(_stats_grid)

	col.add_child(SmTheme.make_label("PERSONAL BESTS", SmTheme.SIZE_HEADING, SmTheme.TEXT))
	_bests = VBoxContainer.new()
	_bests.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bests.add_theme_constant_override("separation", 10)
	col.add_child(_bests)

	# In-app report + block overlays (SPEC §15 / Apple 1.2). Added last so they
	# overlay the whole screen; hidden until opened from the header actions.
	_report_dialog = ReportDialogScene.instantiate()
	_report_dialog.visible = false
	add_child(_report_dialog)
	_block_dialog = BlockConfirmScene.instantiate()
	_block_dialog.visible = false
	_block_dialog.blocked.connect(_on_user_blocked)
	add_child(_block_dialog)

# ---------------------------------------------------------------------------
# UGC safety actions (SPEC §15 / Apple Guideline 1.2)
# ---------------------------------------------------------------------------
# Show report/block only for another user's profile (never your own, and only
# when the server gave a user id to act on).
func _refresh_safety_actions() -> void:
	var can: bool = _profile != null and _profile.user_id != "" and _profile.user_id != Api.current_user().user_id
	if _report_btn != null:
		_report_btn.visible = can
	if _block_btn != null:
		_block_btn.visible = can

# Open the report dialog for the viewed user (kind=user).
func report_user() -> void:
	if _profile == null or _profile.user_id == "":
		return
	_ensure_built()
	_report_dialog.open({
		"kind": "user",
		"target_id": _profile.user_id,
		"title": "@" + _profile.handle,
	})

# Open the block-confirm dialog for the viewed user.
func block_viewed_user() -> void:
	if _profile == null or _profile.user_id == "":
		return
	_ensure_built()
	_block_dialog.open({
		"user_id": _profile.user_id,
		"display_name": "@" + _profile.handle,
	})

# After a server-confirmed block, their content is now hidden server-side — go
# back to the board (an honest reflection of the new state).
func _on_user_blocked(_user_id: String) -> void:
	GameFlow.to_state(GameFlow.State.LEADERBOARD)

# Dialog instances (headless-drivable from tests).
func report_dialog():
	_ensure_built()
	return _report_dialog

func block_dialog():
	_ensure_built()
	return _block_dialog
