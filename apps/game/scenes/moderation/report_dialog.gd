# ReportDialog (scenes/moderation) — the in-app CONTENT REPORT flow (SPEC §15;
# Apple App-Store Guideline 1.2 — every app with user-generated content must let
# a user report objectionable content in-app).
#
# A reusable modal opened over any reportable surface (a song, a campaign, an
# artist, or another user). It shows a REASON picker (mirroring the contract
# ReportReason enum) + an OPTIONAL free-text note, and on Submit files the report
# through the `Api` autoload (POST /reports → the server's moderation queue). The
# CLIENT never decides anything — it files the intent; the server records it and
# an admin reviews it (authority boundary, SPEC §14/§15). Reporting is refused in
# OFFLINE/FIXTURE mode (honest, never faked), and the dialog surfaces that plainly.
#
# Built off-tree (nodes created in `open()`/`_ensure_built()`, not only `_ready`)
# so it is drivable headlessly (SPEC §23). The pure `payload()` mapping (dialog
# state → the CreateReportInput body) is unit-tested without a socket. Referenced
# by scene path / preload by hosts (no `class_name`).
extends Control

# Emitted once the SERVER accepts the report (status/report_id in the payload).
signal reported(report_id: String, status: String)
# Emitted when the player dismisses without reporting.
signal cancelled()
# Emitted whenever the dialog hides (after reported or cancelled).
signal closed()

# Human labels for each contract ReportReason, in Api.REPORT_REASONS order.
const REASON_LABELS := {
	"copyright": "Copyright infringement",
	"inappropriate_content": "Inappropriate or offensive content",
	"spam": "Spam or misleading",
	"impersonation": "Impersonation",
	"other": "Something else",
}

# What is being reported.
var _kind: String = ""
var _target_id: String = ""
var _title_text: String = ""

var _busy: bool = false
var _built: bool = false

# UI refs
var _panel: PanelContainer = null
var _title: Label = null
var _subject_label: Label = null
var _reason_picker: OptionButton = null
var _note_field: TextEdit = null
var _status: Label = null
var _submit_btn: Button = null
var _cancel_btn: Button = null

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_ensure_built()
	visible = false

# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

# Open the dialog for one target. `request` keys:
#   kind       (String, required) — one of Api.REPORT_KINDS (song/campaign/artist/user)
#   target_id  (String, required) — the id of the reported entity
#   title      (String)           — a human label for what is being reported
func open(request: Dictionary) -> void:
	_ensure_built()
	_kind = str(request.get("kind", ""))
	_target_id = str(request.get("target_id", ""))
	_title_text = str(request.get("title", ""))
	_busy = false
	if _reason_picker != null and _reason_picker.get_item_count() > 0:
		_reason_picker.selected = 0
	if _note_field != null:
		_note_field.text = ""
	if _status != null:
		_status.visible = false
	visible = true
	_render()

# The reason string currently chosen (the contract ReportReason value), mapped
# from the picker's selected index. PURE — no await.
func selected_reason() -> String:
	if _reason_picker == null:
		return Api.REPORT_REASONS[0]
	var idx := _reason_picker.selected
	if idx < 0 or idx >= Api.REPORT_REASONS.size():
		return Api.REPORT_REASONS[0]
	return Api.REPORT_REASONS[idx]

# The optional note text (trimmed).
func note_text() -> String:
	return _note_field.text.strip_edges() if _note_field != null else ""

# The exact CreateReportInput body this dialog would POST. PURE — the dialog →
# payload mapping tested directly (SPEC §23). `details` is omitted when blank.
func payload() -> Dictionary:
	return Api.report_body(_kind, _target_id, selected_reason(), note_text())

# Whether the dialog has a valid target to submit.
func can_submit() -> bool:
	return _kind != "" and _target_id != "" and not _busy

# Submit the report. Routes through Api.report_content; the SERVER records it in
# the moderation queue (SPEC §15). Honest success/error UX; refused offline.
func submit() -> void:
	_ensure_built()
	if not can_submit():
		return
	_busy = true
	_set_controls_enabled(false)
	_show_status("Sending report…", SmTheme.MUTED)
	var res: ApiResult = await Api.report_content(_kind, _target_id, selected_reason(), note_text())
	_busy = false
	if res != null and res.ok:
		var report_id := str(res.data.get("report_id", "")) if res.data is Dictionary else ""
		var status := str(res.data.get("status", "open")) if res.data is Dictionary else "open"
		reported.emit(report_id, status)
		_show_status("Thanks — this has been sent to our moderation team.", SmTheme.GREEN)
		_hide()
		return
	_set_controls_enabled(true)
	var msg := res.message if res != null else "Please try again."
	if res != null and res.code == "unprocessable":
		msg = "Reporting needs a connection — please try again online."
	_show_status("Couldn't send the report: %s" % msg, SmTheme.MAGENTA)

func cancel() -> void:
	if _busy:
		return
	cancelled.emit()
	_hide()

# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------
func _hide() -> void:
	visible = false
	closed.emit()

func _show_status(text: String, color: Color) -> void:
	_ensure_built()
	_status.text = text
	_status.add_theme_color_override("font_color", color)
	_status.visible = true

func _set_controls_enabled(enabled: bool) -> void:
	if _submit_btn != null:
		_submit_btn.disabled = not (enabled and can_submit())
	if _cancel_btn != null:
		_cancel_btn.disabled = not enabled
	if _reason_picker != null:
		_reason_picker.disabled = not enabled
	if _note_field != null:
		_note_field.editable = enabled

func _render() -> void:
	_ensure_built()
	var kind_word := _kind_word(_kind)
	_title.text = "Report this %s" % kind_word
	if _title_text != "":
		_subject_label.text = _title_text
		_subject_label.visible = true
	else:
		_subject_label.visible = false
	_submit_btn.disabled = not can_submit()

func _kind_word(kind: String) -> String:
	match kind:
		"song": return "song"
		"campaign": return "campaign"
		"artist": return "artist"
		"user": return "user"
		_: return "content"

func _ensure_built() -> void:
	if _built:
		return
	_built = true
	set_anchors_preset(Control.PRESET_FULL_RECT)

	# Dim scrim behind the panel; tapping it cancels.
	var scrim := ColorRect.new()
	scrim.color = Color(0, 0, 0, 0.72)
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed:
			cancel())
	add_child(scrim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(780, 0)
	_panel.add_theme_stylebox_override("panel", SmTheme.panel_style(SmTheme.MAGENTA, 24, 36))
	center.add_child(_panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 18)
	_panel.add_child(col)

	_title = SmTheme.make_label("Report", SmTheme.SIZE_HEADING, SmTheme.MAGENTA)
	col.add_child(_title)

	_subject_label = SmTheme.make_label("", SmTheme.SIZE_BODY, SmTheme.TEXT)
	_subject_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_subject_label)

	col.add_child(SmTheme.make_label("Why are you reporting this?", SmTheme.SIZE_LABEL, SmTheme.MUTED))
	_reason_picker = OptionButton.new()
	_reason_picker.add_theme_font_size_override("font_size", SmTheme.SIZE_BODY)
	for reason in Api.REPORT_REASONS:
		_reason_picker.add_item(str(REASON_LABELS.get(reason, str(reason).capitalize())))
	_reason_picker.selected = 0
	col.add_child(_reason_picker)

	col.add_child(SmTheme.make_label("Add a note (optional)", SmTheme.SIZE_LABEL, SmTheme.MUTED))
	_note_field = TextEdit.new()
	_note_field.custom_minimum_size = Vector2(0, 160)
	_note_field.placeholder_text = "Anything that helps us review this…"
	col.add_child(_note_field)

	_status = SmTheme.make_label("", SmTheme.SIZE_LABEL, SmTheme.MUTED)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.visible = false
	col.add_child(_status)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 14)
	buttons.alignment = BoxContainer.ALIGNMENT_END
	col.add_child(buttons)

	_cancel_btn = SmTheme.make_button("Cancel", SmTheme.MUTED)
	_cancel_btn.pressed.connect(cancel)
	buttons.add_child(_cancel_btn)

	_submit_btn = SmTheme.make_button("Submit report", SmTheme.MAGENTA, true)
	_submit_btn.pressed.connect(func(): await submit())
	buttons.add_child(_submit_btn)
