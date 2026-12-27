# AchievementsScreen (State.ACHIEVEMENTS) — the achievements view (SPEC
# §2A/§3/§9, Phase 5). Reads the achievement catalog + the caller's unlock state
# from GET /achievements via the READ-ONLY ProgressionService and renders an
# unlocked / in-progress list with per-achievement progress bars. Achievements
# are SERVER-granted on accepted ranked submissions; the client only DISPLAYS
# them — they are cosmetic/noncompetitive (no pay-to-win, SPEC §9/§10).
#
# Styled to the brand (SmTheme / ProgressionUi). Test seam: `bind(resp)` builds +
# populates from an AchievementsResponse with no network/tree (headless).
extends Control

var _service: ProgressionService = null

var _status: Label = null
var _overall: ProgressBar = null
var _list: VBoxContainer = null
var _built: bool = false

var _resp: ProgressionDTO.AchievementsResponse = null

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_ensure_built()
	_service = ProgressionService.new()
	await _refresh()

func _refresh() -> void:
	if _service == null:
		_service = ProgressionService.new()
	var resp: ProgressionDTO.AchievementsResponse = await _service.fetch_achievements()
	if resp == null:
		_status.text = "Could not load achievements — %s" % _service.last_error()
		_status.add_theme_color_override("font_color", SmTheme.MAGENTA)
		return
	bind(resp, _service.last_was_fixture())

func bind(resp: ProgressionDTO.AchievementsResponse, is_fixture: bool = false) -> void:
	_ensure_built()
	_resp = resp
	_populate(resp, is_fixture)

# ---------------------------------------------------------------------------
func _ensure_built() -> void:
	if _built:
		return
	_built = true
	add_child(ProgressionUi.scrim())

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 56)
	margin.add_theme_constant_override("margin_right", 56)
	margin.add_theme_constant_override("margin_top", 72 + int(SmSafeArea.top()))
	margin.add_theme_constant_override("margin_bottom", 72)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 16)
	margin.add_child(root)

	root.add_child(ProgressionUi.header("Achievements", "Milestones & skill"))

	_status = SmTheme.make_label("Loading…", SmTheme.SIZE_BODY, SmTheme.MUTED)
	root.add_child(_status)

	_overall = ProgressionUi.mini_bar(0, 1, SmTheme.GREEN)
	root.add_child(_overall)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 12)
	scroll.add_child(_list)

	var back := ProgressionUi.back_button()
	back.pressed.connect(func(): GameFlow.to_state(GameFlow.State.WORLD_BOARD))
	root.add_child(back)

func _populate(resp: ProgressionDTO.AchievementsResponse, is_fixture: bool) -> void:
	for c in _list.get_children():
		c.queue_free()
	if resp == null:
		return
	var suffix := "  ·  sample data" if is_fixture else ""
	_status.text = "%d / %d unlocked%s" % [resp.unlocked_count, resp.total_count, suffix]
	_status.add_theme_color_override("font_color", SmTheme.TEXT)
	_overall.max_value = maxi(1, resp.total_count)
	_overall.value = clampi(resp.unlocked_count, 0, maxi(1, resp.total_count))

	# Unlocked first, then in-progress (SPEC §9 "rewarding"): surface what the
	# player has, then what is close.
	var unlocked: Array = []
	var locked: Array = []
	for a in resp.achievements:
		if a.unlocked:
			unlocked.append(a)
		else:
			locked.append(a)
	for a in unlocked:
		_list.add_child(_achievement_row(a))
	for a in locked:
		_list.add_child(_achievement_row(a))

func _achievement_row(a: ProgressionDTO.AchievementProgress) -> PanelContainer:
	var accent := ProgressionUi.category_color(a.category)
	var card := ProgressionUi.panel(accent if a.unlocked else SmTheme.MUTED, 18, 20)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 6)
	card.add_child(col)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	col.add_child(head)
	var title_color := SmTheme.TEXT if a.unlocked else SmTheme.MUTED
	var title := SmTheme.make_label(a.title, SmTheme.SIZE_BODY, title_color)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	head.add_child(ProgressionUi.chip(ProgressionUi.category_label(a.category), accent))
	if a.unlocked:
		head.add_child(ProgressionUi.chip("UNLOCKED", SmTheme.GREEN))

	col.add_child(SmTheme.make_label(a.description, SmTheme.SIZE_SMALL, SmTheme.MUTED))

	if not a.unlocked:
		col.add_child(ProgressionUi.mini_bar(a.progress, a.target, accent))
		col.add_child(SmTheme.make_label("%d / %d" % [a.progress, a.target], SmTheme.SIZE_SMALL, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_RIGHT))
	return card

# --- Test accessors ---------------------------------------------------------
func unlocked_count() -> int:
	return _resp.unlocked_count if _resp != null else 0

func total_count() -> int:
	return _resp.total_count if _resp != null else 0

func row_count() -> int:
	return _list.get_child_count() if _list != null else 0
