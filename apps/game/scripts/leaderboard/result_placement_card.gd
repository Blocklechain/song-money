# ResultPlacementCard — the player's leaderboard PLACEMENT surfaced on the
# results screen (SPEC §4 result/personal-best, §16 competitive integrity, §2C
# shareable results). A self-contained Control the results surface embeds after a
# ranked submission resolves.
#
# It renders ONLY what the server returned — the recomputed, ranked score — and
# never invents a rank from the client's claimed score (SPEC §16). Two ways in:
#   * bind_submission(SubmissionResult, …) — straight from POST /scores (the submit
#     flow already has the server's outcome + rank + personal_best).
#   * load_for_submission(submission_id)    — fetch GET /scores/:id/share (the
#     shareable card) via LeaderboardService; the headless smoke path.
# An ACCEPTED result shows its rank + a NEW BEST flag; a FLAGGED/suspicious one is
# shown honestly as "Submitted — under review", not a fabricated placement.
#
# Actions: "View Leaderboard" (opens the song-scoped board via GameFlow) and
# "Share" (builds the public URL/text via ShareFormatter, copies it to the
# clipboard best-effort, and emits `share_requested` with the payload).
#
# Ownership note: the results SCREEN belongs to another subsystem (scripts/results)
# — this card is a drop-in it instantiates (`ResultPlacementCard.new()`), so the
# placement lives entirely inside the Phase-4 leaderboard deliverable. See the
# rootLevelNeeds note for the one-line wiring.
class_name ResultPlacementCard
extends Control

# The results screen / a ranked flow connects these to drive navigation + a
# native share sheet (owned at the app edge; this card never assumes one exists).
signal view_leaderboard_requested(song_id: String)
signal share_requested(payload: Dictionary)
signal profile_requested(handle: String)

var _boards: LeaderboardService = null

# UI nodes.
var _headline: Label = null
var _rank_label: Label = null
var _detail: Label = null
var _share_row: HBoxContainer = null
var _view_btn: Button = null
var _share_btn: Button = null
var _built: bool = false

# Bound state.
var _song_id: String = ""
var _handle: String = ""
var _shareable = null                # ScoreDTO.ShareableResult (when known)
var _share_base: String = ""         # override for tests; "" → ShareFormatter default
var _can_share: bool = false
var _loading: bool = false

func _ready() -> void:
	_build()

# Let a caller (or a test) pin the public website base used for share URLs.
func set_share_base(base: String) -> void:
	_share_base = base

# ---------------------------------------------------------------------------
# Binding — from a POST /scores SubmissionResult (the submit flow)
# ---------------------------------------------------------------------------
# `song_id`/`song_title` come from the active chart (the submission result does
# not echo them). A shareable card still needs a fetch (GET /scores/:id/share);
# callers that want the full share payload call load_for_submission after, but the
# placement itself renders immediately from the submission.
func bind_submission(submission, song_id: String = "", song_title: String = "", handle: String = "") -> void:
	_ensure_built()
	_song_id = song_id
	_handle = handle
	if submission == null:
		_render_unavailable()
		return
	if submission.is_flagged() or not submission.suspicious_reasons.is_empty():
		_render_under_review()
		return
	# Accepted: show the ranked placement.
	_headline.text = "LEADERBOARD"
	_headline.add_theme_color_override("font_color", SmTheme.CYAN)
	if submission.has_rank and submission.rank > 0:
		_rank_label.text = ShareFormatter.rank_label(submission.rank)
		_rank_label.add_theme_color_override("font_color", _rank_accent(submission.rank))
	else:
		_rank_label.text = "Ranked"
		_rank_label.add_theme_color_override("font_color", SmTheme.VIOLET)
	var bits: Array = []
	if submission.personal_best:
		bits.append("NEW PERSONAL BEST")
	var ctx := song_title if song_title != "" else "this song"
	bits.append("on %s" % ctx)
	_detail.text = "   ·   ".join(bits)
	_detail.visible = true
	_view_btn.visible = _song_id != ""
	# A share card needs the GET /scores/:id/share fetch — enabled once we have it.
	_set_share_enabled(false)

# ---------------------------------------------------------------------------
# Binding — from GET /scores/:id/share (the shareable card)
# ---------------------------------------------------------------------------
func bind_shareable(share) -> void:
	_ensure_built()
	_shareable = share
	if share == null:
		_render_unavailable()
		return
	_song_id = share.song_id
	_handle = share.user_handle
	_headline.text = "LEADERBOARD"
	_headline.add_theme_color_override("font_color", SmTheme.CYAN)
	if share.has_rank and share.rank > 0:
		_rank_label.text = ShareFormatter.rank_label(share.rank)
		_rank_label.add_theme_color_override("font_color", _rank_accent(share.rank))
	else:
		_rank_label.text = "Ranked"
		_rank_label.add_theme_color_override("font_color", SmTheme.VIOLET)
	var bits: Array = ["%s · %s" % [share.grade, ShareFormatter.accuracy_text(share.accuracy)]]
	if share.song_title != "":
		bits.append("on %s" % share.song_title)
	_detail.text = "   ·   ".join(bits)
	_detail.visible = true
	_view_btn.visible = _song_id != ""
	_set_share_enabled(true)

# Fetch the shareable card for a submission and render it. Returns the
# ShareableResult (null when the server 404s — flagged/unpublished — SPEC §16).
func load_for_submission(submission_id: String):
	_ensure_built()
	if submission_id == "" or _loading:
		return null
	if _boards == null:
		_boards = LeaderboardService.new()
	_loading = true
	var share = await _boards.fetch_shareable(submission_id)
	_loading = false
	bind_shareable(share)
	return share

# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------
# Build the public share payload and emit it (copying to the clipboard as a
# best-effort fallback). Returns the payload so a caller/test can read it.
func share() -> Dictionary:
	if _shareable == null:
		return {}
	var payload := ShareFormatter.share_payload(_shareable, _share_base)
	var blurb := ShareFormatter.share_blurb(_shareable, _share_base)
	if blurb != "" and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(blurb)
	share_requested.emit(payload)
	return payload

func view_leaderboard() -> void:
	if _song_id == "":
		return
	GameFlow.pending_song_id = _song_id
	GameFlow.pending_leaderboard_scope = LeaderboardDTO.SCOPE_SONG
	view_leaderboard_requested.emit(_song_id)
	# Best-effort direct navigation when nobody else owns it.
	if view_leaderboard_requested.get_connections().size() <= 0:
		GameFlow.to_state(GameFlow.State.LEADERBOARD)

# --- inspection helpers (tests + UI) ---------------------------------------
func rank_text() -> String:
	_ensure_built()
	return _rank_label.text

func detail_text() -> String:
	_ensure_built()
	return _detail.text

func can_share() -> bool:
	return _can_share

func shareable() :
	return _shareable

# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------
func _render_under_review() -> void:
	_headline.text = "SUBMITTED"
	_headline.add_theme_color_override("font_color", SmTheme.AMBER)
	_rank_label.text = "Under review"
	_rank_label.add_theme_color_override("font_color", SmTheme.AMBER)
	_detail.text = "Your score is being verified before it joins the ranking."
	_detail.visible = true
	_view_btn.visible = _song_id != ""
	_set_share_enabled(false)

func _render_unavailable() -> void:
	_headline.text = "LEADERBOARD"
	_headline.add_theme_color_override("font_color", SmTheme.MUTED)
	_rank_label.text = "—"
	_rank_label.add_theme_color_override("font_color", SmTheme.MUTED)
	_detail.text = "Ranking unavailable."
	_detail.visible = true
	_view_btn.visible = _song_id != ""
	_set_share_enabled(false)

func _set_share_enabled(on: bool) -> void:
	_can_share = on
	if _share_btn != null:
		_share_btn.visible = on

func _rank_accent(rank: int) -> Color:
	match rank:
		1: return SmTheme.AMBER
		2: return SmTheme.CYAN
		3: return SmTheme.MAGENTA
		_: return SmTheme.VIOLET

func _ensure_built() -> void:
	if not _built:
		_build()

func _build() -> void:
	if _built:
		return
	_built = true
	set_anchors_preset(Control.PRESET_FULL_RECT)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", SmTheme.panel_style(SmTheme.CYAN, 22, 24))
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	panel.add_child(col)

	_headline = SmTheme.make_label("LEADERBOARD", SmTheme.SIZE_LABEL, SmTheme.CYAN, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(_headline)

	_rank_label = SmTheme.make_label("—", SmTheme.SIZE_TITLE, SmTheme.VIOLET, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(_rank_label)

	_detail = SmTheme.make_label("", SmTheme.SIZE_BODY, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.visible = false
	col.add_child(_detail)

	_share_row = HBoxContainer.new()
	_share_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_share_row.add_theme_constant_override("separation", 20)
	col.add_child(_share_row)
	_view_btn = SmTheme.make_button("View Leaderboard", SmTheme.VIOLET)
	_view_btn.visible = false
	_view_btn.pressed.connect(view_leaderboard)
	_share_row.add_child(_view_btn)
	_share_btn = SmTheme.make_button("Share", SmTheme.MAGENTA, true)
	_share_btn.visible = false
	_share_btn.pressed.connect(func(): share())
	_share_row.add_child(_share_btn)
