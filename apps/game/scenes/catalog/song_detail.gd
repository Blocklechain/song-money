# SongDetailScreen (State.SONG_DETAIL) — one song's public detail (SPEC §8/§10/§13).
#
# Reads GameFlow.pending_song_id, loads the detail via the `Catalog` service, and
# shows cover/title/artist, genre + duration + popularity, difficulty availability
# (with per-chart note counts), unlock status, the artist's Listen/Follow external
# links (SPEC §13 — pasted PUBLIC URLs, opened in the OS browser; NO API/OAuth),
# a preview control (the artist's uploaded-master-derived clip), and the action:
#
#   * UNLOCKED song → one Play button per available difficulty, which performs the
#     Phase-2 gameplay handoff (GameFlow.pending_difficulty → PLAYING). The actual
#     chart/audio download+cache is the Phase-3 net build-agent's job.
#   * LOCKED song → an Unlock action that opens the UnlockConfirmDialog
#     (confirm-before-spend — SPEC §10): the modal shows the SERVER-AUTHORITATIVE
#     balance and the 1-token cost and spends ONE unlock token server-side via the
#     `Economy` service only on Confirm (permanent; idempotent). On success the
#     screen flips to the Play actions.
extends Control

const UnlockConfirmScene := preload("res://scenes/economy/unlock_confirm.tscn")
const ReportDialogScene := preload("res://scenes/moderation/report_dialog.tscn")

# Overflow menu item ids (the "⋯" safety menu — SPEC §15 / Apple 1.2).
const _MENU_REPORT_SONG := 0
const _MENU_REPORT_ARTIST := 1

var _detail = null  # CatalogDTO.SongDetail
var _title: Label = null
var _artist: Label = null
var _meta: Label = null
var _tier: Label = null
var _badge: LockBadge = null
var _preview_btn: Button = null
var _actions: VBoxContainer = null
var _links: HBoxContainer = null
var _status: Label = null
var _preview: PreviewPlayer = null
var _unlock_dialog = null  # UnlockConfirmDialog (confirm-before-spend overlay)
var _report_dialog = null  # ReportDialog (in-app content report overlay — SPEC §15)
var _overflow: MenuButton = null
var _built: bool = false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()
	if GameFlow.pending_song_id != "":
		await load_song(GameFlow.pending_song_id)

func load_song(song_id: String) -> void:
	_ensure_built()
	_detail = await Catalog.fetch_song(song_id)
	_render()

func is_unlocked() -> bool:
	return _detail != null and _detail.unlock != null and _detail.unlock.unlocked

func detail():
	return _detail

# Open the confirm-before-spend modal for this locked song (SPEC §10). The modal
# shows the server balance + the 1-token cost and only spends on Confirm.
func request_unlock() -> void:
	if _detail == null or is_unlocked():
		return
	_ensure_built()
	var free_to_unlock: bool = _detail.unlock != null and _detail.unlock.free_to_unlock
	await _unlock_dialog.open({
		"song_id": _detail.song_id,
		"title": _detail.title,
		"free_to_unlock": free_to_unlock,
	})

# The modal's unlocked signal — fold the server-confirmed unlock into the detail
# and flip the screen to the Play actions.
func _on_dialog_unlocked(song_id: String, source: String) -> void:
	if _detail == null or song_id != _detail.song_id:
		return
	if _detail.unlock != null:
		_detail.unlock.unlocked = true
		_detail.unlock.source = source
	_render()

# The confirm-before-spend modal instance (headless-drivable from tests).
func unlock_dialog():
	_ensure_built()
	return _unlock_dialog

# --- In-app reporting (SPEC §15 / Apple Guideline 1.2) ---------------------
# Overflow "⋯" menu selection → open the report dialog for the song or artist.
func _on_overflow_selected(id: int) -> void:
	match id:
		_MENU_REPORT_SONG:
			report_song()
		_MENU_REPORT_ARTIST:
			report_artist()

# Open the report dialog for this song (kind=song).
func report_song() -> void:
	if _detail == null:
		return
	_ensure_built()
	_report_dialog.open({
		"kind": "song",
		"target_id": _detail.song_id,
		"title": _detail.title,
	})

# Open the report dialog for this song's artist (kind=artist).
func report_artist() -> void:
	if _detail == null or _detail.artist == null:
		return
	_ensure_built()
	_report_dialog.open({
		"kind": "artist",
		"target_id": _detail.artist.artist_id,
		"title": _detail.artist.display_name,
	})

# The report dialog instance (headless-drivable from tests).
func report_dialog():
	_ensure_built()
	return _report_dialog

# Unlock this song directly (spends one unlock token server-side; idempotent —
# SPEC §10). The UI routes through `request_unlock()` → the confirm modal, which
# calls Economy.unlock on Confirm; this remains the underlying spend primitive.
func unlock() -> void:
	if _detail == null:
		return
	var res = await Economy.unlock(_detail.song_id)
	if res != null and res.unlocked:
		if _detail.unlock != null:
			_detail.unlock.unlocked = true
			_detail.unlock.source = res.source
		_render()

# Difficulty → gameplay handoff (mirrors the Phase-2 song-select screen).
func play(difficulty: String) -> void:
	if not is_unlocked():
		return
	if _preview != null:
		_preview.stop()
	GameFlow.pending_difficulty = difficulty
	# Hand the song's artist-selected VisualizerConfig to the gameplay scene (SPEC
	# §7); it drives the shared VisualizerHost, clamped by the player's settings.
	# Empty when the song stores none → gameplay uses the brand default.
	GameFlow.pending_visualizer = _detail.visualizer if _detail != null else {}
	GameFlow.to_state(GameFlow.State.PLAYING)

func preview_player() -> PreviewPlayer:
	_ensure_built()
	return _preview

# ---------------------------------------------------------------------------
func _on_preview() -> void:
	if _detail == null:
		return
	var p = await Catalog.fetch_preview(_detail.song_id)
	await _preview.toggle(_detail.song_id, p)

func _back() -> void:
	if _preview != null:
		_preview.stop()
	GameFlow.to_state(GameFlow.State.DISCOVER)

# --- UI --------------------------------------------------------------------
func _ensure_built() -> void:
	if not _built:
		_build()

func _build() -> void:
	if _built:
		return
	_built = true
	var bg := ColorRect.new()
	bg.color = SmTheme.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	_preview = PreviewPlayer.new()
	_preview.name = "PreviewPlayer"
	add_child(_preview)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 56)
	margin.add_theme_constant_override("margin_right", 56)
	margin.add_theme_constant_override("margin_top", 72)
	margin.add_theme_constant_override("margin_bottom", 72)
	add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 20)
	margin.add_child(col)

	var back := SmTheme.make_button("‹ Back", SmTheme.MUTED)
	back.pressed.connect(_back)
	col.add_child(back)

	_title = SmTheme.make_label("", SmTheme.SIZE_TITLE, SmTheme.TEXT)
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_artist = SmTheme.make_label("", SmTheme.SIZE_HEADING, SmTheme.MUTED)
	col.add_child(_title)
	col.add_child(_artist)
	_meta = SmTheme.make_label("", SmTheme.SIZE_LABEL, SmTheme.MUTED)
	col.add_child(_meta)

	var badge_row := HBoxContainer.new()
	badge_row.add_theme_constant_override("separation", 12)
	col.add_child(badge_row)
	_badge = LockBadge.new()
	badge_row.add_child(_badge)
	_tier = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.MAGENTA)
	badge_row.add_child(_tier)
	_preview_btn = SmTheme.make_button("▶ Preview", SmTheme.CYAN)
	_preview_btn.pressed.connect(func(): await _on_preview())
	badge_row.add_child(_preview_btn)

	# Overflow "⋯" safety menu (SPEC §15 / Apple Guideline 1.2): report this song
	# or its artist. This is the affordance the App-Review notes point reviewers to.
	_overflow = MenuButton.new()
	_overflow.text = "⋯"
	_overflow.flat = false
	_overflow.add_theme_font_size_override("font_size", SmTheme.SIZE_HEADING)
	_overflow.add_theme_color_override("font_color", SmTheme.MUTED)
	_overflow.add_theme_stylebox_override("normal", SmTheme.button_style(SmTheme.MUTED))
	var popup := _overflow.get_popup()
	popup.add_item("Report song", _MENU_REPORT_SONG)
	popup.add_item("Report artist", _MENU_REPORT_ARTIST)
	popup.id_pressed.connect(_on_overflow_selected)
	badge_row.add_child(_overflow)

	_actions = VBoxContainer.new()
	_actions.add_theme_constant_override("separation", 14)
	col.add_child(_actions)

	col.add_child(SmTheme.make_label("LISTEN ON", SmTheme.SIZE_LABEL, SmTheme.MUTED))
	_links = HBoxContainer.new()
	_links.add_theme_constant_override("separation", 12)
	col.add_child(_links)

	_status = SmTheme.make_label("Loading…", SmTheme.SIZE_BODY, SmTheme.MUTED)
	col.add_child(_status)

	# Confirm-before-spend unlock modal (SPEC §10). Added last so it overlays the
	# whole detail screen; starts hidden and only spends on explicit Confirm.
	_unlock_dialog = UnlockConfirmScene.instantiate()
	_unlock_dialog.visible = false
	_unlock_dialog.unlocked.connect(_on_dialog_unlocked)
	add_child(_unlock_dialog)

	# In-app content report overlay (SPEC §15 / Apple 1.2). Hidden until opened
	# from the overflow menu; files a report server-side, never fakes success.
	_report_dialog = ReportDialogScene.instantiate()
	_report_dialog.visible = false
	add_child(_report_dialog)

func _render() -> void:
	_ensure_built()
	if _detail == null:
		_status.text = "Couldn't load this song."
		_status.visible = true
		return
	_status.visible = false
	_title.text = _detail.title
	_artist.text = _detail.artist.display_name if _detail.artist != null else ""
	_meta.text = _meta_line()
	if _detail.popularity != null:
		_tier.text = str(_detail.popularity.tier).to_upper()
	_badge.bind_status(_detail.unlock)
	_preview_btn.visible = _detail.preview_url != ""
	_build_actions()
	_build_links()

func _meta_line() -> String:
	var parts: Array[String] = []
	if _detail.genre != "":
		parts.append(str(_detail.genre).capitalize())
	if _detail.has_duration and _detail.duration_ms > 0:
		var secs := int(_detail.duration_ms / 1000.0)
		parts.append("%d:%02d" % [secs / 60, secs % 60])
	if _detail.popularity != null and _detail.popularity.unique_players > 0:
		parts.append("%s players" % _format_count(_detail.popularity.unique_players))
	return "   ·   ".join(parts)

func _format_count(n: int) -> String:
	if n >= 1000:
		return "%.1fk" % (n / 1000.0)
	return str(n)

func _build_actions() -> void:
	for c in _actions.get_children():
		_actions.remove_child(c)
		c.free()
	if is_unlocked():
		# One Play button per available difficulty, annotated with its note count.
		for diff in _detail.difficulties:
			var accent := SmTheme.CYAN
			if diff == Difficulty.MEDIUM:
				accent = SmTheme.VIOLET
			elif diff == Difficulty.HARD:
				accent = SmTheme.MAGENTA
			var label := "Play · %s" % Difficulty.label(diff)
			var info = _detail.chart_for(diff)
			if info != null and info.note_count > 0:
				label += "  (%d notes)" % info.note_count
			var b := SmTheme.make_button(label, accent, true)
			b.pressed.connect(play.bind(diff))
			_actions.add_child(b)
	else:
		var free: bool = _detail.unlock != null and _detail.unlock.free_to_unlock
		var label := "Unlock Free" if free else "Unlock (1 token)"
		var ub := SmTheme.make_button(label, SmTheme.GREEN, true)
		ub.pressed.connect(func(): await request_unlock())
		_actions.add_child(ub)

func _build_links() -> void:
	for c in _links.get_children():
		_links.remove_child(c)
		c.free()
	if _detail.external_links.is_empty():
		_links.add_child(SmTheme.make_label("—", SmTheme.SIZE_BODY, SmTheme.MUTED))
		return
	var artist_id: String = _detail.artist.artist_id if _detail.artist != null else ""
	var song_id: String = _detail.song_id
	for link in _detail.external_links:
		if not (link is Dictionary):
			continue
		var provider_raw := str(link.get("provider", "link"))
		var provider := provider_raw.capitalize()
		var url := str(link.get("url", ""))
		var click_kind := _link_click_kind(provider_raw)
		var b := SmTheme.make_button(provider, SmTheme.CYAN)
		# Keyless link-out only (SPEC §13): open the pasted PUBLIC URL in the OS
		# browser. No Spotify/SoundCloud API, OAuth, or key is ever used. On open we
		# also fire a client-originated analytics beacon (PHASE6 §1) — a link + an
		# event, no credentials — so artist analytics can count on-platform clicks.
		b.pressed.connect(_open_external_link.bind(url, click_kind, song_id, artist_id))
		_links.add_child(b)

# Open a pasted public link and fire its link-click analytics beacon (SPEC §13 /
# PHASE6 §1). Keyless: just the URL + the event kind, never any API/OAuth.
func _open_external_link(url: String, click_kind: String, song_id: String, artist_id: String) -> void:
	if url == "":
		return
	if click_kind != "":
		Api.record_analytics_event(click_kind, song_id, artist_id)
	OS.shell_open(url)

# Map an external-link provider to its canonical analytics event kind (must match
# the contracts AnalyticsEventKind enum exactly). Only Spotify / SoundCloud are
# counted as link clicks; any other provider fires no beacon ("").
func _link_click_kind(provider: String) -> String:
	match provider.to_lower():
		"spotify":
			return "spotify_link_click"
		"soundcloud":
			return "soundcloud_link_click"
		_:
			return ""
