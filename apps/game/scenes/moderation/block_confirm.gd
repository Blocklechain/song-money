# BlockConfirmDialog (scenes/moderation) — the in-app BLOCK USER flow (SPEC §15;
# Apple App-Store Guideline 1.2 — users can block abusive users).
#
# A reusable confirmation modal opened over an artist/user surface. It explains
# what blocking does (the server hides that user's content/interactions from the
# viewer's reads) and, on Confirm, blocks the user through the `Api` autoload
# (POST /moderation/blocks). The CLIENT only files the intent — the SERVER
# persists the block and honors it in every read path (SPEC §15/§27). Blocking is
# refused in OFFLINE/FIXTURE mode (honest, never faked), and the dialog says so.
#
# Built off-tree so it is drivable headlessly (SPEC §23). The pure `target_id()`
# mapping is unit-tested without a socket. Referenced by scene path (no class_name).
extends Control

# Emitted once the SERVER confirms the block.
signal blocked(user_id: String)
# Emitted when the player dismisses without blocking.
signal cancelled()
# Emitted whenever the dialog hides (after blocked or cancelled).
signal closed()

var _user_id: String = ""
var _display_name: String = ""

var _busy: bool = false
var _built: bool = false

# UI refs
var _panel: PanelContainer = null
var _title: Label = null
var _body_label: Label = null
var _status: Label = null
var _confirm_btn: Button = null
var _cancel_btn: Button = null

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_ensure_built()
	visible = false

# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

# Open the dialog for one user. `request` keys:
#   user_id       (String, required) — the user to block
#   display_name  (String)           — a human label for who is being blocked
func open(request: Dictionary) -> void:
	_ensure_built()
	_user_id = str(request.get("user_id", ""))
	_display_name = str(request.get("display_name", ""))
	_busy = false
	if _status != null:
		_status.visible = false
	visible = true
	_render()

# The user id this dialog would block (what the POST body carries). PURE.
func target_id() -> String:
	return _user_id

func can_confirm() -> bool:
	return _user_id != "" and not _busy

# Confirm the block. Routes through Api.block_user; the SERVER persists + honors
# it (SPEC §15). Honest success/error UX; refused offline.
func confirm() -> void:
	_ensure_built()
	if not can_confirm():
		return
	_busy = true
	_set_controls_enabled(false)
	_show_status("Blocking…", SmTheme.MUTED)
	var res: ApiResult = await Api.block_user(_user_id)
	_busy = false
	if res != null and res.ok:
		blocked.emit(_user_id)
		_show_status("Blocked. You won't see their content anymore.", SmTheme.GREEN)
		_hide()
		return
	_set_controls_enabled(true)
	var msg := res.message if res != null else "Please try again."
	if res != null and res.code == "unprocessable":
		msg = "Blocking needs a connection — please try again online."
	_show_status("Couldn't block this user: %s" % msg, SmTheme.MAGENTA)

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
	if _confirm_btn != null:
		_confirm_btn.disabled = not (enabled and can_confirm())
	if _cancel_btn != null:
		_cancel_btn.disabled = not enabled

func _render() -> void:
	_ensure_built()
	var who := _display_name if _display_name != "" else "this user"
	_title.text = "Block %s?" % who
	_body_label.text = "You won't see %s's songs, campaigns or interactions. You can unblock them later from your account." % who
	_confirm_btn.disabled = not can_confirm()

func _ensure_built() -> void:
	if _built:
		return
	_built = true
	set_anchors_preset(Control.PRESET_FULL_RECT)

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
	_panel.custom_minimum_size = Vector2(720, 0)
	_panel.add_theme_stylebox_override("panel", SmTheme.panel_style(SmTheme.MAGENTA, 24, 36))
	center.add_child(_panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 18)
	_panel.add_child(col)

	_title = SmTheme.make_label("Block user?", SmTheme.SIZE_HEADING, SmTheme.MAGENTA)
	col.add_child(_title)

	_body_label = SmTheme.make_label("", SmTheme.SIZE_BODY, SmTheme.TEXT)
	_body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_body_label)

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

	_confirm_btn = SmTheme.make_button("Block", SmTheme.MAGENTA, true)
	_confirm_btn.pressed.connect(func(): await confirm())
	buttons.add_child(_confirm_btn)
