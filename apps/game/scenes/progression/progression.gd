# ProgressionScreen (State.PROGRESSION) — the player's progression view (SPEC
# §2A/§3/§9, Phase 5). Shows the SERVER-authoritative XP bar, level, rank tier +
# its badge, stars and lifetime totals, read from GET /progression via the
# READ-ONLY ProgressionService. The client NEVER computes or sets progression —
# it only displays what the server returns (awards happen on accepted ranked
# submissions, SPEC §9/§16; no pay-to-win / no gambling, SPEC §9/§10).
#
# Styled to the brand (SmTheme / ProgressionUi): deep-midnight bg, electric
# violet/cyan/magenta accents, bold type, glass panels (SPEC §3).
#
# Test seam: `bind(resp)` builds + populates the UI from a ProgressionResponse
# with no network and no SceneTree (headless), so progression_screens_test.gd can
# assert the view reflects server values. `_ready` is the live path (fetch → bind).
extends Control

var _service: ProgressionService = null

# UI (built once; populated per response).
var _status: Label = null
var _body: VBoxContainer = null
var _built: bool = false

# Captured widgets + the bound response (test hooks).
var _resp: ProgressionDTO.ProgressionResponse = null
var _rank_badge: PanelContainer = null
var _xp_bar: ProgressBar = null
var _level_label: Label = null
var _stars_label: Label = null

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_ensure_built()
	_service = ProgressionService.new()
	await _refresh()

# Live fetch → bind. Null response surfaces a clean error (never a crash).
func _refresh() -> void:
	if _service == null:
		_service = ProgressionService.new()
	var resp: ProgressionDTO.ProgressionResponse = await _service.fetch_me()
	if resp == null:
		_status.text = "Could not load progression — %s" % _service.last_error()
		_status.add_theme_color_override("font_color", SmTheme.MAGENTA)
		return
	_set_source_label(_service.last_was_fixture())
	bind(resp)

# Populate the view from a response (headless-testable; no tree/network needed).
func bind(resp: ProgressionDTO.ProgressionResponse) -> void:
	_ensure_built()
	_resp = resp
	_populate(resp)

# ---------------------------------------------------------------------------
func _ensure_built() -> void:
	if _built:
		return
	_built = true
	add_child(ProgressionUi.scrim())

	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 56)
	margin.add_theme_constant_override("margin_right", 56)
	margin.add_theme_constant_override("margin_top", 72 + int(SmSafeArea.top()))
	margin.add_theme_constant_override("margin_bottom", 72)
	scroll.add_child(margin)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 20)
	margin.add_child(root)

	root.add_child(ProgressionUi.header("Progression", "Your journey"))

	_status = SmTheme.make_label("Loading…", SmTheme.SIZE_SMALL, SmTheme.MUTED)
	root.add_child(_status)

	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 20)
	root.add_child(_body)

	var back := ProgressionUi.back_button()
	back.pressed.connect(func(): GameFlow.to_state(GameFlow.State.WORLD_BOARD))
	root.add_child(back)

func _set_source_label(is_fixture: bool) -> void:
	if is_fixture:
		_status.text = "Offline — sample data"
		_status.add_theme_color_override("font_color", SmTheme.AMBER)
	else:
		_status.text = "Live"
		_status.add_theme_color_override("font_color", SmTheme.GREEN)

func _populate(resp: ProgressionDTO.ProgressionResponse) -> void:
	for c in _body.get_children():
		c.queue_free()
	if resp == null:
		return
	var st := resp.state
	var accent := ProgressionUi.rank_color(st.rank)

	# Hero: rank badge + level + XP bar.
	var hero := ProgressionUi.panel(accent)
	_body.add_child(hero)
	var hero_col := VBoxContainer.new()
	hero_col.add_theme_constant_override("separation", 14)
	hero.add_child(hero_col)

	var badge_row := HBoxContainer.new()
	badge_row.add_theme_constant_override("separation", 16)
	hero_col.add_child(badge_row)
	_rank_badge = ProgressionUi.rank_badge(st.rank, SmTheme.SIZE_HEADING)
	badge_row.add_child(_rank_badge)
	_level_label = SmTheme.make_label("Level %d" % st.level, SmTheme.SIZE_HEADING, SmTheme.TEXT)
	badge_row.add_child(_level_label)

	_xp_bar = ProgressionUi.xp_bar(resp.xp_into_level, resp.xp_for_level, accent)
	hero_col.add_child(_xp_bar)
	hero_col.add_child(SmTheme.make_label(_xp_caption(resp), SmTheme.SIZE_SMALL, SmTheme.MUTED))

	# Headline stats.
	var stats := HBoxContainer.new()
	stats.alignment = BoxContainer.ALIGNMENT_CENTER
	stats.add_theme_constant_override("separation", 40)
	_body.add_child(stats)
	_stars_label = SmTheme.make_label(str(st.stars), SmTheme.SIZE_HEADING, SmTheme.AMBER, HORIZONTAL_ALIGNMENT_CENTER)
	var star_cell := VBoxContainer.new()
	star_cell.add_theme_constant_override("separation", 2)
	star_cell.add_child(_stars_label)
	star_cell.add_child(SmTheme.make_label("STARS", SmTheme.SIZE_SMALL, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	stats.add_child(star_cell)
	stats.add_child(ProgressionUi.stat("Songs", str(st.totals.songs_played), SmTheme.CYAN))
	stats.add_child(ProgressionUi.stat("Full Combos", str(st.totals.full_combos), SmTheme.VIOLET))
	stats.add_child(ProgressionUi.stat("Perfect", str(st.totals.perfect_plays), SmTheme.MAGENTA))

	# Lifetime totals panel.
	var totals := ProgressionUi.panel(SmTheme.VIOLET)
	_body.add_child(totals)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 48)
	grid.add_theme_constant_override("v_separation", 10)
	totals.add_child(grid)
	_total_row(grid, "Distinct songs", st.totals.distinct_songs)
	_total_row(grid, "Distinct artists", st.totals.distinct_artists)
	_total_row(grid, "Ranked submissions", st.totals.ranked_submissions)
	_total_row(grid, "S grades", st.totals.s_grades)
	_total_row(grid, "Best combo", st.totals.best_combo)

	# Per-chart star records (SPEC §9 stars).
	_body.add_child(SmTheme.make_label("Star records (%d)" % resp.song_stars.size(), SmTheme.SIZE_BODY, SmTheme.TEXT))
	if resp.song_stars.is_empty():
		_body.add_child(SmTheme.make_label("Clear songs to earn up to 3 stars each.", SmTheme.SIZE_SMALL, SmTheme.MUTED))
	else:
		for rec in resp.song_stars:
			_body.add_child(_star_record_row(rec))

func _xp_caption(resp: ProgressionDTO.ProgressionResponse) -> String:
	if resp.xp_for_level <= 0:
		return "Max level — %d XP total" % resp.state.xp
	var remaining := maxi(0, resp.xp_for_level - resp.xp_into_level)
	return "%d / %d XP  ·  %d to next level" % [resp.xp_into_level, resp.xp_for_level, remaining]

func _total_row(grid: GridContainer, caption: String, value: int) -> void:
	grid.add_child(SmTheme.make_label(caption, SmTheme.SIZE_SMALL, SmTheme.MUTED))
	grid.add_child(SmTheme.make_label(str(value), SmTheme.SIZE_SMALL, SmTheme.TEXT, HORIZONTAL_ALIGNMENT_RIGHT))

func _star_record_row(rec: ProgressionDTO.SongStarRecord) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var name_label := SmTheme.make_label("%s · %s" % [rec.song_id, rec.difficulty.capitalize()], SmTheme.SIZE_SMALL, SmTheme.TEXT)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	row.add_child(ProgressionUi.stars_row(rec.stars, ProgressionDTO.MAX_STARS_PER_CHART, SmTheme.SIZE_SMALL))
	return row

# --- Test accessors ---------------------------------------------------------
func displayed_rank() -> String:
	return _resp.state.rank if _resp != null else ""

func displayed_level() -> int:
	return _resp.state.level if _resp != null else 0

func xp_bar() -> ProgressBar:
	return _xp_bar
