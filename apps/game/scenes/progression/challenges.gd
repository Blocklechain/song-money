# ChallengesScreen (State.CHALLENGES) — the daily / weekly challenges view (SPEC
# §2A/§3/§9 retention, Phase 5). Reads the current server-time daily + weekly
# challenges from GET /challenges via the READ-ONLY ProgressionService and
# renders their progress. Challenges are activity/skill based and
# SERVER-authoritative (progress accrues on accepted submissions); the client
# only DISPLAYS them. The pool is a fixed, inspectable set chosen deterministically
# from server time — never spend-based, no gambling / loot boxes (SPEC §9).
#
# Styled to the brand (SmTheme / ProgressionUi). Test seam: `bind(resp)` builds +
# populates from a ChallengesResponse with no network/tree (headless).
extends Control

var _service: ProgressionService = null

var _status: Label = null
var _list: VBoxContainer = null
var _built: bool = false

var _resp: ProgressionDTO.ChallengesResponse = null

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_ensure_built()
	_service = ProgressionService.new()
	await _refresh()

func _refresh() -> void:
	if _service == null:
		_service = ProgressionService.new()
	var resp: ProgressionDTO.ChallengesResponse = await _service.fetch_challenges()
	if resp == null:
		_status.text = "Could not load challenges — %s" % _service.last_error()
		_status.add_theme_color_override("font_color", SmTheme.MAGENTA)
		return
	bind(resp, _service.last_was_fixture())

func bind(resp: ProgressionDTO.ChallengesResponse, is_fixture: bool = false) -> void:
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

	root.add_child(ProgressionUi.header("Challenges", "Daily & weekly"))

	_status = SmTheme.make_label("Loading…", SmTheme.SIZE_SMALL, SmTheme.MUTED)
	root.add_child(_status)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 14)
	scroll.add_child(_list)

	var back := ProgressionUi.back_button()
	back.pressed.connect(func(): GameFlow.to_state(GameFlow.State.WORLD_BOARD))
	root.add_child(back)

func _populate(resp: ProgressionDTO.ChallengesResponse, is_fixture: bool) -> void:
	for c in _list.get_children():
		c.queue_free()
	if resp == null:
		return
	var suffix := "  ·  sample data" if is_fixture else ""
	_status.text = "As of %s%s" % [resp.server_time, suffix]

	_add_section("Daily", SmTheme.CYAN, resp.daily)
	_add_section("Weekly", SmTheme.MAGENTA, resp.weekly)

func _add_section(title: String, accent: Color, items: Array) -> void:
	_list.add_child(SmTheme.make_label(title.to_upper(), SmTheme.SIZE_BODY, accent))
	if items.is_empty():
		_list.add_child(SmTheme.make_label("No active %s challenge." % title.to_lower(), SmTheme.SIZE_SMALL, SmTheme.MUTED))
		return
	for cp in items:
		_list.add_child(_challenge_card(cp, accent))

func _challenge_card(cp: ProgressionDTO.ChallengeProgress, accent: Color) -> PanelContainer:
	var completed := cp.status == ProgressionDTO.STATUS_COMPLETED
	var card := ProgressionUi.panel(SmTheme.GREEN if completed else accent, 18, 20)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 6)
	card.add_child(col)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	col.add_child(head)
	var title := SmTheme.make_label(cp.challenge.title, SmTheme.SIZE_BODY, SmTheme.TEXT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	if completed:
		head.add_child(ProgressionUi.chip("COMPLETE", SmTheme.GREEN))

	col.add_child(SmTheme.make_label(cp.challenge.description, SmTheme.SIZE_SMALL, SmTheme.MUTED))
	col.add_child(ProgressionUi.mini_bar(cp.progress, cp.target, SmTheme.GREEN if completed else accent))

	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 12)
	col.add_child(foot)
	var prog := SmTheme.make_label("%d / %d" % [cp.progress, cp.target], SmTheme.SIZE_SMALL, SmTheme.MUTED)
	prog.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(prog)
	foot.add_child(SmTheme.make_label("+%d XP" % cp.challenge.reward_xp, SmTheme.SIZE_SMALL, SmTheme.AMBER, HORIZONTAL_ALIGNMENT_RIGHT))
	return card

# --- Test accessors ---------------------------------------------------------
func daily_count() -> int:
	return _resp.daily.size() if _resp != null else 0

func weekly_count() -> int:
	return _resp.weekly.size() if _resp != null else 0

func status_text() -> String:
	return _status.text if _status != null else ""
