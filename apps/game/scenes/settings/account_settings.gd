# AccountSettings — the player-facing Account & Privacy screen (SPEC §14, §15).
# One account is both player and artist; this screen covers the App-Store-required
# pieces the game must expose on-device: terms/privacy acceptance, a privacy
# (analytics) consent toggle, a "download my data" export, and account DELETION
# with a clear grace window + username confirmation.
#
# The SERVER owns every decision (SPEC §16/§27) — this screen only reflects state
# from AccountApi and submits intents. Like the other settings sub-screens it is
# SELF-CONTAINED and runs standalone (emits `closed`); wiring it into the Settings
# hub / GameFlow is cross-cutting and lead-owned (see scripts/settings/README.md
# and docs/PHASE7_ACCOUNT.md rootLevelNeeds).
extends Control

signal closed

var _api: AccountApi = null
var _status: Label = null
var _terms_label: Label = null
var _deletion_label: Label = null
var _confirm_field: LineEdit = null
var _accept_btn: Button = null
var _cancel_btn: Button = null
var _terms_status: Dictionary = {}
var _deletion: Dictionary = {}

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_api = AccountApi.new()
	add_child(_api)
	_build_ui()
	_refresh()

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = SmTheme.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(scroll)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 18)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(col)

	col.add_child(SmTheme.make_label("Account & Privacy", SmTheme.SIZE_TITLE, SmTheme.VIOLET, HORIZONTAL_ALIGNMENT_CENTER))

	_status = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.MUTED)
	col.add_child(_status)

	# --- Terms & Privacy ---
	col.add_child(SmTheme.make_label("Terms & Privacy", SmTheme.SIZE_HEADING, SmTheme.CYAN))
	_terms_label = SmTheme.make_label("Loading…", SmTheme.SIZE_BODY)
	col.add_child(_terms_label)
	_accept_btn = SmTheme.make_button("Accept current policies", SmTheme.VIOLET, true)
	_accept_btn.pressed.connect(_on_accept_terms)
	col.add_child(_accept_btn)

	# --- Privacy consent ---
	col.add_child(SmTheme.make_label("Privacy", SmTheme.SIZE_HEADING, SmTheme.CYAN))
	var analytics_on := SmTheme.make_button("Enable product analytics", SmTheme.CYAN)
	analytics_on.pressed.connect(_on_set_consent.bind("analytics", true))
	col.add_child(analytics_on)
	var analytics_off := SmTheme.make_button("Disable product analytics", SmTheme.MUTED)
	analytics_off.pressed.connect(_on_set_consent.bind("analytics", false))
	col.add_child(analytics_off)

	# --- Data export ---
	col.add_child(SmTheme.make_label("Download your data", SmTheme.SIZE_HEADING, SmTheme.CYAN))
	col.add_child(SmTheme.make_label(
		"Export a copy of your data, including your token ledger and purchases.",
		SmTheme.SIZE_SMALL, SmTheme.MUTED))
	var export_btn := SmTheme.make_button("Request data export", SmTheme.CYAN)
	export_btn.pressed.connect(_on_request_export)
	col.add_child(export_btn)

	# --- Account deletion ---
	col.add_child(SmTheme.make_label("Delete account", SmTheme.SIZE_HEADING, SmTheme.MAGENTA))
	col.add_child(SmTheme.make_label(
		"Deleting erases your personal info (profile, email, gameplay). We keep an ANONYMIZED record of your token ledger, purchases and moderation history to meet legal requirements — it no longer identifies you.",
		SmTheme.SIZE_SMALL, SmTheme.MUTED))
	_deletion_label = SmTheme.make_label("", SmTheme.SIZE_BODY, SmTheme.AMBER)
	col.add_child(_deletion_label)
	_confirm_field = LineEdit.new()
	_confirm_field.placeholder_text = "Type your username to confirm"
	col.add_child(_confirm_field)
	var delete_btn := SmTheme.make_button("Request account deletion", SmTheme.MAGENTA, true)
	delete_btn.pressed.connect(_on_request_deletion)
	col.add_child(delete_btn)
	_cancel_btn = SmTheme.make_button("Cancel deletion", SmTheme.GREEN)
	_cancel_btn.pressed.connect(_on_cancel_deletion)
	col.add_child(_cancel_btn)

	# --- Back ---
	var back_btn := SmTheme.make_button("Back", SmTheme.MUTED)
	back_btn.pressed.connect(_on_back)
	col.add_child(back_btn)

func _refresh() -> void:
	if Api.is_offline():
		_set_status("Offline — account actions need a live connection.")
		_terms_label.text = "(unavailable offline)"
		_accept_btn.visible = false
		_cancel_btn.visible = false
		return
	if not Api.is_signed_in():
		_set_status("Sign in to manage your account.")
		return
	_set_status("")
	await _load_terms()
	await _load_deletion()

func _load_terms() -> void:
	var r: ApiResult = await _api.get_terms()
	if not r.ok:
		_terms_label.text = "Could not load policy status."
		return
	_terms_status = r.data
	var outstanding := AccountApi.outstanding_terms(_terms_status)
	if outstanding.is_empty():
		_terms_label.text = "All current policies accepted."
		_accept_btn.visible = false
	else:
		_terms_label.text = "Action needed: %s" % ", ".join(outstanding)
		_accept_btn.visible = true

func _load_deletion() -> void:
	var r: ApiResult = await _api.get_deletion()
	# 404 => no request (honest empty state), not an error worth surfacing.
	_deletion = r.data if (r.ok and r.data is Dictionary) else {}
	_deletion_label.text = AccountApi.deletion_summary(_deletion)
	_cancel_btn.visible = AccountApi.can_cancel_deletion(_deletion)

func _on_accept_terms() -> void:
	if Api.is_offline():
		return
	var r: ApiResult = await _api.accept_terms(AccountApi.current_policy_pairs(_terms_status))
	if r.ok:
		_terms_status = r.data
		await _load_terms()
		_set_status("Policies accepted.")
	else:
		_set_status("Could not record acceptance: %s" % r.message)

func _on_set_consent(kind: String, granted: bool) -> void:
	if Api.is_offline():
		return
	var r: ApiResult = await _api.set_consent(kind, granted)
	_set_status("Updated." if r.ok else "Could not update: %s" % r.message)

func _on_request_export() -> void:
	if Api.is_offline():
		return
	var r: ApiResult = await _api.request_export()
	if r.ok:
		var url := AccountApi.export_download_url(r.data)
		_set_status("Export ready. Open: %s" % url if url != "" else "Export requested.")
	else:
		_set_status("Could not start export: %s" % r.message)

func _on_request_deletion() -> void:
	if Api.is_offline():
		return
	var confirm_name := _confirm_field.text.strip_edges()
	if confirm_name == "":
		_set_status("Type your username to confirm.")
		return
	var r: ApiResult = await _api.request_deletion(confirm_name)
	if r.ok:
		_deletion = r.data
		_deletion_label.text = AccountApi.deletion_summary(_deletion)
		_cancel_btn.visible = AccountApi.can_cancel_deletion(_deletion)
		_set_status("Deletion scheduled.")
	else:
		_set_status("Could not request deletion: %s" % r.message)

func _on_cancel_deletion() -> void:
	if Api.is_offline():
		return
	var r: ApiResult = await _api.cancel_deletion()
	if r.ok:
		_deletion = r.data
		_deletion_label.text = AccountApi.deletion_summary(_deletion)
		_cancel_btn.visible = false
		_set_status("Deletion cancelled.")
	else:
		_set_status("Could not cancel: %s" % r.message)

func _set_status(text: String) -> void:
	if _status != null:
		_status.text = text

func _on_back() -> void:
	if closed.get_connections().size() > 0:
		closed.emit()
	else:
		queue_free()
