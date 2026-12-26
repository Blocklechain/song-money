# CampaignHomeRows — the home-screen discovery rows for campaigns (SPEC §8/§11):
# "Featured campaigns" and "Free to unlock". A reusable widget the home/discover
# screen embeds (it is NOT its own full-screen nav state — the rows live inside the
# home screen).
#
# It fetches ACTIVE campaigns through the READ-ONLY CampaignService, splits them
# into the featured + free-unlock lists using the SERVER-provided flags (the client
# never curates featured placement — that is admin-only, SPEC §11), renders a
# brand-styled card per campaign (artwork frame, title, artist, SERVER-time status
# chip + live countdown, track/free counts), and wires each card → the campaign
# page via the CampaignNav handoff (pending_* + register_view). Offline/dev reads
# come from bundled fixtures and are labelled honestly ("sample data").
#
# Composition follows the house pattern: an idempotent `build()` seam so a headless
# test composes without _ready (SPEC §23). The Root mount names + public methods are
# a stable contract (asserted by the scene smoke test).
extends Control

# Emitted when a campaign card is chosen (the handoff also runs via CampaignNav).
signal campaign_selected(campaign_id: String)

var _service: CampaignService = null
var _list = null   # CampaignDTO.ListResponse
var _built := false

var featured_row: VBoxContainer = null
var free_unlock_row: VBoxContainer = null
var status_label: Label = null

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	build()
	# Self-arm the campaign-page nav registration so a card tap can navigate even
	# before the lead wires State.CAMPAIGN into GameFlow (see CampaignNav).
	CampaignNav.ensure_registered(GameFlow)
	await load_rows()

func set_service(service: CampaignService) -> void:
	_service = service

func _ensure_service() -> CampaignService:
	if _service == null:
		_service = CampaignService.new()
	return _service

func build() -> void:
	if _built:
		return
	_built = true
	var root := VBoxContainer.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 20)
	add_child(root)
	featured_row = _row("FeaturedRow", "Featured campaigns", root)
	free_unlock_row = _row("FreeUnlockRow", "Free to unlock", root)
	status_label = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.AMBER)
	status_label.name = "StatusLabel"
	status_label.visible = false
	root.add_child(status_label)

# Fetch active campaigns and populate the two rows. READ-ONLY.
func load_rows() -> void:
	if not _built:
		build()
	var svc := _ensure_service()
	_list = await svc.fetch_active_campaigns()
	_render()

# The parsed list (featured()/free_unlock() helpers live on it). May be empty.
func list_response():
	return _list

func featured() -> Array:
	return _list.featured() if _list != null else []

func free_unlock() -> Array:
	return _list.free_unlock() if _list != null else []

# Card → campaign-page handoff (SPEC §11). Navigates via CampaignNav and emits the
# signal so an embedding screen can react.
func open_campaign(campaign_id: String) -> bool:
	var ok := CampaignNav.open_campaign(GameFlow, campaign_id)
	if ok:
		campaign_selected.emit(campaign_id)
	return ok

# ---------------------------------------------------------------------------
# Render
# ---------------------------------------------------------------------------
func _render() -> void:
	_fill(featured_row, featured(), SmTheme.VIOLET)
	_fill(free_unlock_row, free_unlock(), SmTheme.GREEN)
	if status_label != null:
		if _ensure_service().last_was_fixture():
			var total: int = _list.campaigns.size() if _list != null else 0
			status_label.text = "Sample data (offline) — %d active campaign%s." % [total, "" if total == 1 else "s"]
			status_label.visible = true
		else:
			status_label.visible = false

# Fill one row with campaign cards (clears previous cards, keeps the Header at 0).
func _fill(row: VBoxContainer, items: Array, accent: Color) -> void:
	if row == null:
		return
	for i in range(row.get_child_count() - 1, 0, -1):
		var c := row.get_child(i)
		row.remove_child(c)
		c.free()
	if items.is_empty():
		row.add_child(SmTheme.make_label("No campaigns right now.", SmTheme.SIZE_SMALL, SmTheme.MUTED))
		return
	# A horizontally-scrolling strip of cards (mobile-friendly discovery row).
	var scroll := ScrollContainer.new()
	scroll.name = "Strip"
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0, 220)
	row.add_child(scroll)
	var strip := HBoxContainer.new()
	strip.add_theme_constant_override("separation", 14)
	scroll.add_child(strip)
	for c in items:
		strip.add_child(_card(c, accent))

# One campaign card — a tappable glass panel: status chip, title, artist,
# countdown, counts. Everything SERVER-authoritative/read-only.
func _card(summary, accent: Color) -> Button:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(320, 0)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_stylebox_override("normal", SmTheme.panel_style(accent, 18, 18))
	var hover := SmTheme.panel_style(accent, 18, 18)
	hover.bg_color = Color(accent.r, accent.g, accent.b, 0.20)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", hover)
	var id: String = summary.id
	btn.pressed.connect(func(): open_campaign(id))

	var col := VBoxContainer.new()
	col.set_anchors_preset(Control.PRESET_FULL_RECT)
	col.add_theme_constant_override("separation", 6)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(col)

	var chip := SmTheme.make_label("  %s  " % CampaignFormat.status_chip(summary), SmTheme.SIZE_SMALL, CampaignFormat.status_color(summary), HORIZONTAL_ALIGNMENT_CENTER)
	chip.add_theme_stylebox_override("normal", SmTheme.pill_style(CampaignFormat.status_color(summary)))
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var chip_wrap := HBoxContainer.new()
	chip_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip_wrap.add_child(chip)
	col.add_child(chip_wrap)

	var title := SmTheme.make_label(summary.title, SmTheme.SIZE_BODY, SmTheme.TEXT)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(title)

	var artist := SmTheme.make_label(summary.artist.display_name if summary.artist != null else "", SmTheme.SIZE_SMALL, SmTheme.CYAN)
	artist.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(artist)

	var when := SmTheme.make_label(CampaignFormat.time_remaining_label(summary), SmTheme.SIZE_SMALL, CampaignFormat.status_color(summary))
	when.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(when)

	var counts := SmTheme.make_label(CampaignFormat.counts_line(summary), SmTheme.SIZE_SMALL, SmTheme.MUTED)
	counts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(counts)
	return btn

# ---------------------------------------------------------------------------
func _row(mount_name: String, header_text: String, parent: Node) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = mount_name
	box.add_theme_constant_override("separation", 10)
	parent.add_child(box)
	var header := SmTheme.make_label(header_text, SmTheme.SIZE_HEADING, SmTheme.CYAN)
	header.name = "Header"
	box.add_child(header)
	return box
