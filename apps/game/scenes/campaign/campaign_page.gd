# CampaignPage (reserved State.CAMPAIGN) — the in-game campaign page (SPEC §11).
#
# The finished campaign surface, built on the Phase-6 foundation seams. It shows
# the artwork, artist, description, live time-remaining + status chip, the ordered
# tracklist (with each track's free-unlock badge, difficulty chips and RESOLVED
# per-song visualizer), the campaign goals, and the campaign-specific leaderboard
# (SPEC §11). The play entry launches a track through CampaignNav, which resolves
# the campaign's per-song visualizer override into the Phase-5 VisualizerHost path
# (GameFlow.pending_visualizer → game.gd) with NO change to the gameplay scene.
#
# Everything here is READ-ONLY and SERVER-AUTHORITATIVE-respecting: the page only
# displays what the server returns, and the time-remaining/status are derived from
# the campaign payload's SERVER reference time, never the device clock (SPEC §11).
# Offline/dev reads come from bundled fixtures via CampaignService and are labelled
# honestly ("sample data"), exactly like the catalog/leaderboard screens.
#
# Composition follows the house pattern (game.gd / song_detail.gd / leaderboard):
# an idempotent, tree-independent `build()` composes the named MOUNT POINTS so a
# headless test composes without waiting for _ready (SPEC §23); _ready just calls
# build() + loads the pending campaign. The mount node names + the public methods
# are a stable contract (asserted by the scene smoke test).
extends Control

const ReportDialogScene := preload("res://scenes/moderation/report_dialog.tscn")

# Named mount points (direct children of "Root") the page composes + the smoke
# test asserts. Each full-screen section's rich content is (re)built under it.
const MOUNT_NAMES := [
	"Artwork", "ArtistName", "Title", "Description", "TimeRemaining",
	"Tracklist", "Goals", "Leaderboard", "PlayMount", "StatusLabel",
]

var _service: CampaignService = null
var _campaign = null         # CampaignDTO.Campaign
var _leaderboard = null      # LeaderboardDTO.Page
var _built := false

# Mount-point node refs (populated by build()).
var artwork: TextureRect = null
var artist_name: Label = null
var title_label: Label = null
var description_label: Label = null
var time_remaining: Label = null
var status_chip: Label = null          # LIVE / SCHEDULED / ENDED chip inside TimeRemaining row
var tracklist: VBoxContainer = null
var goals: VBoxContainer = null
var leaderboard: VBoxContainer = null
var play_mount: VBoxContainer = null
var status_label: Label = null
var _overflow: MenuButton = null
var _report_dialog = null   # ReportDialog (in-app content report overlay — SPEC §15)

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	build()
	# Self-arm the nav registration so returning here (or deep-linking) works even
	# before the lead wires State.CAMPAIGN into GameFlow (see CampaignNav).
	CampaignNav.ensure_registered(GameFlow)
	var pending := CampaignNav.get_pending_campaign_id(GameFlow)
	if pending != "":
		await load_campaign(pending)

# Inject a CampaignService (tests pass a fixture-backed one). Defaults to a fresh
# service bound to the `Api` autoload (which serves fixtures until the campaign
# endpoints land — see CampaignService).
func set_service(service: CampaignService) -> void:
	_service = service

func _ensure_service() -> CampaignService:
	if _service == null:
		_service = CampaignService.new()
	return _service

# ---------------------------------------------------------------------------
# Composition (idempotent, tree-independent — SPEC §23)
# ---------------------------------------------------------------------------
func build() -> void:
	if _built:
		return
	_built = true

	var bg := ColorRect.new()
	bg.color = SmTheme.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	# "Root" — the padded mount column. The mount CONTRACT keeps it a DIRECT child of
	# this page (asserted as Root/<name> by the smoke test), so it is anchored to the
	# full rect with inset padding rather than nested in margin/scroll wrappers.
	var root := VBoxContainer.new()
	root.name = "Root"
	root.add_theme_constant_override("separation", 18)
	root.anchor_right = 1.0
	root.anchor_bottom = 1.0
	root.offset_left = 48
	root.offset_right = -48
	root.offset_top = 56
	root.offset_bottom = -56
	add_child(root)

	# Header row: Back + an overflow "⋯" safety menu (SPEC §15 / Apple Guideline
	# 1.2) to report this campaign. A plain HBox (not a named mount) so the
	# composition contract (Root/<mount>) is unchanged.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	root.add_child(header)
	var back := SmTheme.make_button("‹ Back", SmTheme.MUTED)
	back.pressed.connect(_on_back)
	back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(back)
	_overflow = MenuButton.new()
	_overflow.text = "⋯"
	_overflow.flat = false
	_overflow.add_theme_font_size_override("font_size", SmTheme.SIZE_HEADING)
	_overflow.add_theme_color_override("font_color", SmTheme.MUTED)
	_overflow.add_theme_stylebox_override("normal", SmTheme.button_style(SmTheme.MUTED))
	var popup := _overflow.get_popup()
	popup.add_item("Report campaign", 0)
	popup.id_pressed.connect(func(_id): report_campaign())
	header.add_child(_overflow)

	# Hero artwork (the TextureRect is the mount; a framed panel is its placeholder
	# until a cover texture is supplied — the page never fetches remote art itself).
	artwork = TextureRect.new()
	artwork.name = "Artwork"
	artwork.custom_minimum_size = Vector2(0, 300)
	artwork.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	artwork.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	artwork.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(artwork)
	var frame := Panel.new()
	frame.name = "Frame"
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.add_theme_stylebox_override("panel", SmTheme.panel_style(SmTheme.VIOLET, 22, 0))
	artwork.add_child(frame)

	title_label = SmTheme.make_label("", SmTheme.SIZE_TITLE, SmTheme.TEXT)
	title_label.name = "Title"
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(title_label)

	artist_name = SmTheme.make_label("", SmTheme.SIZE_HEADING, SmTheme.CYAN)
	artist_name.name = "ArtistName"
	root.add_child(artist_name)

	# Status chip + live countdown, both derived from the payload's SERVER time. The
	# countdown label is the Root/TimeRemaining mount; the chip is a sibling pill so
	# the mount stays a direct child of Root (the composition contract).
	var status_row := HBoxContainer.new()
	status_row.name = "StatusRow"
	status_row.add_theme_constant_override("separation", 12)
	root.add_child(status_row)
	status_chip = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	status_chip.name = "Chip"
	status_chip.add_theme_stylebox_override("normal", SmTheme.pill_style(SmTheme.MUTED))
	status_row.add_child(status_chip)

	time_remaining = SmTheme.make_label("", SmTheme.SIZE_LABEL, SmTheme.MUTED)
	time_remaining.name = "TimeRemaining"
	root.add_child(time_remaining)

	description_label = SmTheme.make_label("", SmTheme.SIZE_BODY, SmTheme.MUTED)
	description_label.name = "Description"
	description_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(description_label)

	play_mount = _section("PlayMount", "PLAY", root)
	tracklist = _section("Tracklist", "TRACKLIST", root)
	goals = _section("Goals", "GOALS", root)
	leaderboard = _section("Leaderboard", "CAMPAIGN LEADERBOARD", root)

	status_label = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.AMBER, HORIZONTAL_ALIGNMENT_CENTER)
	status_label.name = "StatusLabel"
	status_label.visible = false
	root.add_child(status_label)

	# In-app content report overlay (SPEC §15 / Apple 1.2). Added last so it
	# overlays the whole page; hidden until opened from the overflow menu.
	_report_dialog = ReportDialogScene.instantiate()
	_report_dialog.visible = false
	add_child(_report_dialog)

# ---------------------------------------------------------------------------
# Data load (READ-ONLY)
# ---------------------------------------------------------------------------
# Fetch + render one campaign and its default (across-difficulty) leaderboard.
func load_campaign(campaign_id: String) -> void:
	_ensure_built()
	var svc := _ensure_service()
	_campaign = await svc.fetch_campaign(campaign_id)
	if _campaign == null:
		_show_error("Couldn't load this campaign (%s)." % svc.last_code())
		return
	_leaderboard = await svc.fetch_campaign_leaderboard(campaign_id, "")
	_render()

func campaign():
	return _campaign

# --- In-app reporting (SPEC §15 / Apple Guideline 1.2) ---------------------
# Open the report dialog for this campaign (kind=campaign).
func report_campaign() -> void:
	if _campaign == null:
		return
	_ensure_built()
	_report_dialog.open({
		"kind": "campaign",
		"target_id": _campaign.id,
		"title": _campaign.title,
	})

# The report dialog instance (headless-drivable from tests).
func report_dialog():
	_ensure_built()
	return _report_dialog

func campaign_leaderboard():
	return _leaderboard

# A human time-remaining label from the campaign's SERVER reference time (never
# the device clock). Delegates to the shared formatter so the page + home rows
# agree. "" when nothing is loaded.
func time_remaining_text() -> String:
	return CampaignFormat.time_remaining_label(_campaign)

# The RESOLVED visualizer mode for `track` (track override > campaign default >
# brand default ""). Exposed so the UI (and tests) can show/verify what mode a
# track will actually play with — the same resolution CampaignNav.play_track feeds
# to VisualizerHost.
func track_visualizer_mode(track) -> String:
	var cfg := CampaignDTO.resolve_visualizer(_campaign, track)
	return str(cfg.get("mode", ""))

# A display label for a track's resolved visualizer ("Default" when it inherits
# the brand/song default — i.e. no campaign or per-song override).
func track_visualizer_label(track) -> String:
	var mode := track_visualizer_mode(track)
	if mode == "":
		return "Default"
	return str(mode).capitalize()

# Start a track of this campaign (SPEC §4/§7/§11) — resolves the per-song
# visualizer override into the Phase-5 VisualizerHost path via CampaignNav.
func play_track(track, difficulty: String) -> bool:
	return CampaignNav.play_track(GameFlow, _campaign, track, difficulty)

# ---------------------------------------------------------------------------
# Render
# ---------------------------------------------------------------------------
func _render() -> void:
	if _campaign == null:
		return
	status_label.visible = false
	title_label.text = _campaign.title
	artist_name.text = _campaign.artist.display_name if _campaign.artist != null else ""
	description_label.text = _campaign.description
	description_label.visible = _campaign.description != ""

	time_remaining.text = time_remaining_text()
	time_remaining.add_theme_color_override("font_color", CampaignFormat.status_color(_campaign))
	status_chip.text = "  %s  " % CampaignFormat.status_chip(_campaign)
	status_chip.add_theme_stylebox_override("normal", SmTheme.pill_style(CampaignFormat.status_color(_campaign)))

	_render_play()
	_render_tracklist()
	_render_goals()
	_render_leaderboard()
	_render_source_note()

# PLAY: a prominent CTA that launches the first PLAYABLE (unlocked) track with its
# hardest available difficulty, resolving its per-song visualizer (SPEC §11).
func _render_play() -> void:
	_clear_section(play_mount)
	if _campaign.is_read_only():
		play_mount.add_child(_note("This campaign has ended — browse the tracklist below."))
		return
	var track = _first_playable_track()
	if track == null:
		play_mount.add_child(_note("Unlock a track from its song page to play this campaign."))
		return
	var diff := _default_difficulty(track)
	var cta := SmTheme.make_button("▶  Play  ·  %s" % track.song.title, SmTheme.VIOLET, true)
	cta.pressed.connect(func(): play_track(track, diff))
	play_mount.add_child(cta)

# TRACKLIST: one ordered row per track — number, title, free-unlock badge, the
# RESOLVED per-song visualizer, and a Play button per available difficulty when
# the track is unlocked (else an honest Locked chip).
func _render_tracklist() -> void:
	_clear_section(tracklist)
	if _campaign.tracklist.is_empty():
		tracklist.add_child(_note("No tracks yet."))
		return
	for track in _campaign.tracklist:
		tracklist.add_child(_track_card(track))

func _track_card(track) -> PanelContainer:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", SmTheme.panel_style(SmTheme.VIOLET, 16, 18))
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	card.add_child(col)

	# Title line: "1. Neon Horizon".
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	col.add_child(head)
	head.add_child(SmTheme.make_label("%d." % (track.position + 1), SmTheme.SIZE_BODY, SmTheme.CYAN))
	var song_title: String = track.song.title if track.song != null else ""
	var name_lbl := SmTheme.make_label(song_title, SmTheme.SIZE_BODY, SmTheme.TEXT)
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_lbl)
	if track.free_unlock:
		head.add_child(_chip("FREE", SmTheme.GREEN))

	# Meta line: resolved visualizer mode.
	col.add_child(SmTheme.make_label("Visualizer: %s" % track_visualizer_label(track), SmTheme.SIZE_SMALL, SmTheme.MUTED))

	# Actions: play-per-difficulty when unlocked, else a Locked chip.
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	col.add_child(actions)
	if _is_unlocked(track):
		for diff in _difficulties(track):
			var b := SmTheme.make_button(Difficulty.label(diff), _difficulty_accent(diff))
			b.pressed.connect(func(): play_track(track, diff))
			actions.add_child(b)
	else:
		actions.add_child(_chip("LOCKED", SmTheme.MUTED))
	return card

# GOALS: one row per campaign goal — title, description and a cosmetic-reward note
# (rewards are cosmetic/noncompetitive only — SPEC §11).
func _render_goals() -> void:
	_clear_section(goals)
	if _campaign.goals.is_empty():
		goals.add_child(_note("No goals for this campaign."))
		return
	for goal in _campaign.goals:
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", SmTheme.panel_style(SmTheme.MAGENTA, 16, 16))
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 4)
		card.add_child(col)
		var t: String = goal.title if goal.title != "" else _goal_kind_label(goal.kind)
		col.add_child(SmTheme.make_label(t, SmTheme.SIZE_BODY, SmTheme.TEXT))
		if goal.description != "":
			var d := SmTheme.make_label(goal.description, SmTheme.SIZE_SMALL, SmTheme.MUTED)
			d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			col.add_child(d)
		if goal.reward_badge != "":
			col.add_child(SmTheme.make_label("Reward: %s badge" % str(goal.reward_badge).capitalize(), SmTheme.SIZE_SMALL, SmTheme.AMBER))
		goals.add_child(card)

# CAMPAIGN LEADERBOARD: compact ranked rows (SPEC §11). The score shown is the
# SERVER-ranked score — the client never ranks itself (SPEC §16).
func _render_leaderboard() -> void:
	_clear_section(leaderboard)
	var entries: Array = _leaderboard.entries if _leaderboard != null else []
	if entries.is_empty():
		leaderboard.add_child(_note("No ranked scores yet. Be the first!"))
		return
	for entry in entries:
		leaderboard.add_child(_leaderboard_row(entry))

func _leaderboard_row(entry) -> PanelContainer:
	var rank: int = entry.rank if entry.rank > 0 else 0
	var accent := _rank_accent(rank)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", SmTheme.panel_style(accent, 14, 14))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	card.add_child(row)
	var rank_lbl := SmTheme.make_label(ShareFormatter.rank_label(rank), SmTheme.SIZE_BODY, accent)
	rank_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rank_lbl.size_flags_stretch_ratio = 0.2
	row.add_child(rank_lbl)
	var who := SmTheme.make_label(entry.handle, SmTheme.SIZE_BODY, SmTheme.TEXT)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.size_flags_stretch_ratio = 0.46
	row.add_child(who)
	var score := SmTheme.make_label(ShareFormatter.group_thousands(entry.score), SmTheme.SIZE_LABEL, SmTheme.TEXT, HORIZONTAL_ALIGNMENT_RIGHT)
	score.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	score.size_flags_stretch_ratio = 0.34
	row.add_child(score)
	return card

# Honest source/status footer (fixture/offline vs live), like the leaderboard.
func _render_source_note() -> void:
	if status_label == null:
		return
	if _ensure_service().last_was_fixture():
		status_label.text = "Sample data (offline) — live campaigns need a connection."
		status_label.visible = true
	else:
		status_label.visible = false

# ---------------------------------------------------------------------------
# Selection helpers (SERVER data only; the client never grants unlocks)
# ---------------------------------------------------------------------------
func _first_playable_track():
	for track in _campaign.tracklist:
		if _is_unlocked(track):
			return track
	return null

func _is_unlocked(track) -> bool:
	return track != null and track.song != null and track.song.unlock != null and track.song.unlock.unlocked

func _difficulties(track) -> Array:
	if track == null or track.song == null:
		return []
	var out: Array = []
	for d in track.song.difficulties:
		if Difficulty.is_valid(d):
			out.append(d)
	return out

# The hardest available difficulty (the CTA's default) — else easy.
func _default_difficulty(track) -> String:
	var diffs := _difficulties(track)
	if diffs.is_empty():
		return Difficulty.EASY
	return diffs[diffs.size() - 1]

func _difficulty_accent(diff: String) -> Color:
	match diff:
		Difficulty.MEDIUM: return SmTheme.VIOLET
		Difficulty.HARD: return SmTheme.MAGENTA
		_: return SmTheme.CYAN

func _rank_accent(rank: int) -> Color:
	match rank:
		1: return SmTheme.AMBER
		2: return SmTheme.CYAN
		3: return SmTheme.MAGENTA
		_: return SmTheme.VIOLET

func _goal_kind_label(kind: String) -> String:
	match kind:
		CampaignDTO.GOAL_COMPLETE_ALL: return "Complete all tracks"
		CampaignDTO.GOAL_COMPLETE_EVERY_TRACK: return "Complete every track"
		CampaignDTO.GOAL_S_GRADE_ANY: return "S grade on any track"
		CampaignDTO.GOAL_FULL_COMBO: return "Full combo"
		CampaignDTO.GOAL_FINISH_ON_HARD: return "Finish on Hard"
		_: return str(kind).capitalize()

# ---------------------------------------------------------------------------
# UI primitives / internals
# ---------------------------------------------------------------------------
func _ensure_built() -> void:
	if not _built:
		build()

func _on_back() -> void:
	CampaignNav.clear_pending_campaign_id(GameFlow)
	GameFlow.to_state(GameFlow.State.WORLD_BOARD)

func _show_error(message: String) -> void:
	if status_label != null:
		status_label.text = message
		status_label.visible = true

# A titled section VBox mount (header at child 0; rich content (re)built after it).
func _section(mount_name: String, header_text: String, parent: Node) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = mount_name
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 10)
	parent.add_child(box)
	var header := SmTheme.make_label(header_text, SmTheme.SIZE_LABEL, SmTheme.CYAN)
	header.name = "Header"
	box.add_child(header)
	return box

# Clear a section's content, keeping its Header (child 0).
func _clear_section(section: VBoxContainer) -> void:
	if section == null:
		return
	for i in range(section.get_child_count() - 1, 0, -1):
		var c := section.get_child(i)
		section.remove_child(c)
		c.free()

func _note(text: String) -> Label:
	return SmTheme.make_label(text, SmTheme.SIZE_SMALL, SmTheme.MUTED)

func _chip(text: String, accent: Color) -> Label:
	var l := SmTheme.make_label("  %s  " % text, SmTheme.SIZE_SMALL, accent)
	l.add_theme_stylebox_override("normal", SmTheme.pill_style(accent))
	return l
