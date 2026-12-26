# UnlockConfirmDialog (scenes/economy) — the confirm-before-spend unlock flow
# (SPEC §10).
#
# A reusable modal shown over a locked song. It asks the player to confirm
# spending ONE unlock token (or a free-unlock when a campaign covers the song),
# shows the SERVER-AUTHORITATIVE token balance (fetched from GET /wallet via the
# `Economy` service — never a client-computed balance), and on a server-verified
# unlock routes straight into play.
#
# Flow: open(request) → shows cost + the server balance → Confirm spends the
# token server-side (Economy.unlock → Api.unlock_song); the SERVER decides the
# outcome. On success the dialog emits `unlocked` and, when a play difficulty was
# supplied, hands off to gameplay (GameFlow.pending_difficulty + PLAYING) exactly
# like the song-select screen. Unlocks are permanent and idempotent (SPEC §10):
# a replay reports already_unlocked and never spends another token.
#
# Built off-tree (nodes created in `open()`/`_ensure_built()`, not only `_ready`)
# so it is drivable headlessly (SPEC §23). No `class_name` collision — referenced
# by scene path / preload by hosts.
extends Control

# Emitted once the SERVER confirms the unlock (fresh or idempotent replay).
signal unlocked(song_id: String, source: String)
# Emitted when the player dismisses without unlocking.
signal cancelled()
# Emitted whenever the dialog hides (after unlocked or cancelled).
signal closed()

const UNLOCK_COST := 1

var _song_id: String = ""
var _title_text: String = ""
var _free_to_unlock: bool = false
var _play_difficulty: String = ""   # "" → stay; non-empty → route into play on success

# Server-authoritative balance snapshot (null/-1 == unknown / not signed in).
var _balance = null                  # WalletDTO.Balance
var _busy: bool = false
var _built: bool = false

# UI refs
var _panel: PanelContainer = null
var _title: Label = null
var _song_label: Label = null
var _cost_label: Label = null
var _balance_label: Label = null
var _status: Label = null
var _confirm_btn: Button = null
var _cancel_btn: Button = null
var _store_btn: Button = null

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_ensure_built()
	visible = false

# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

# Open the dialog for one song. `request` keys:
#   song_id         (String, required)
#   title           (String)  — the song title to show
#   free_to_unlock  (bool)    — a free-unlock campaign covers it (no token spent)
#   play_difficulty (String)  — if set, route into play on a successful unlock
func open(request: Dictionary) -> void:
	_ensure_built()
	_song_id = str(request.get("song_id", ""))
	_title_text = str(request.get("title", "this song"))
	_free_to_unlock = bool(request.get("free_to_unlock", false))
	_play_difficulty = str(request.get("play_difficulty", ""))
	_busy = false
	_status.text = ""
	_status.visible = false
	visible = true
	# Always reflect the SERVER balance, never a cached client guess (SPEC §10).
	await _refresh_balance()
	_render()

# Whether a confirm can be attempted right now: a free unlock, or a known
# server balance that covers the cost. Unknown balance (not signed in) blocks it.
func can_confirm() -> bool:
	if _song_id == "":
		return false
	if _free_to_unlock:
		return true
	if _balance == null:
		return false
	return _balance.total >= UNLOCK_COST

# Confirm the spend. Routes through the Economy facade → Api.unlock_song; the
# server owns the spend + the authoritative post-unlock balance (SPEC §10). This
# never fabricates success — it acts only on a non-null, unlocked server result.
func confirm() -> void:
	_ensure_built()
	if _busy or _song_id == "":
		return
	if not can_confirm():
		_show_status("Not enough unlock tokens — get more in the Store.", SmTheme.AMBER)
		return
	_busy = true
	_set_controls_enabled(false)
	_show_status("Unlocking…", SmTheme.MUTED)
	var res = await Economy.unlock(_song_id)
	_busy = false
	if res == null or not res.unlocked:
		_set_controls_enabled(true)
		_show_status("Couldn't unlock this song. Please try again.", SmTheme.MAGENTA)
		return
	# Server confirmed. Fold its authoritative balance into the display.
	if res.unlock_balance != null:
		_balance = res.unlock_balance
		_render_balance()
	unlocked.emit(_song_id, res.source)
	if _play_difficulty != "":
		# Hand off to gameplay exactly like the song-select screen (SPEC §2A/§4).
		GameFlow.pending_difficulty = _play_difficulty
		_hide()
		GameFlow.to_state(GameFlow.State.PLAYING)
	else:
		_show_status("Unlocked. Enjoy!", SmTheme.GREEN)
		_hide()

func cancel() -> void:
	if _busy:
		return
	cancelled.emit()
	_hide()

# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------
func _refresh_balance() -> void:
	var wallet = await Economy.refresh_wallet()
	_balance = wallet.unlock if wallet != null else null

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
	_title.text = "Unlock this song?"
	_song_label.text = _title_text
	if _free_to_unlock:
		_cost_label.text = "Free unlock — no token spent"
		_cost_label.add_theme_color_override("font_color", SmTheme.CYAN)
	else:
		_cost_label.text = "Costs %d unlock token%s · unlock is permanent" % [UNLOCK_COST, ("" if UNLOCK_COST == 1 else "s")]
		_cost_label.add_theme_color_override("font_color", SmTheme.TEXT)
	_render_balance()

func _render_balance() -> void:
	_ensure_built()
	var can := can_confirm()
	if _balance == null:
		_balance_label.text = "Sign in to unlock songs."
		_balance_label.add_theme_color_override("font_color", SmTheme.AMBER)
	else:
		_balance_label.text = "You have %d unlock token%s" % [_balance.total, ("" if _balance.total == 1 else "s")]
		_balance_label.add_theme_color_override("font_color", SmTheme.MUTED if can else SmTheme.AMBER)
	# The Store shortcut only matters when a (paid) unlock can't be afforded.
	_store_btn.visible = (not _free_to_unlock) and (not can)
	_confirm_btn.disabled = _busy or not can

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
	_panel.custom_minimum_size = Vector2(760, 0)
	_panel.add_theme_stylebox_override("panel", SmTheme.panel_style(SmTheme.VIOLET, 24, 36))
	center.add_child(_panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 18)
	_panel.add_child(col)

	_title = SmTheme.make_label("Unlock this song?", SmTheme.SIZE_HEADING, SmTheme.VIOLET)
	col.add_child(_title)

	_song_label = SmTheme.make_label("", SmTheme.SIZE_TITLE, SmTheme.TEXT)
	_song_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_song_label)

	_cost_label = SmTheme.make_label("", SmTheme.SIZE_BODY, SmTheme.TEXT)
	col.add_child(_cost_label)

	_balance_label = SmTheme.make_label("", SmTheme.SIZE_LABEL, SmTheme.MUTED)
	col.add_child(_balance_label)

	_status = SmTheme.make_label("", SmTheme.SIZE_LABEL, SmTheme.MUTED)
	_status.visible = false
	col.add_child(_status)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 14)
	buttons.alignment = BoxContainer.ALIGNMENT_END
	col.add_child(buttons)

	_store_btn = SmTheme.make_button("Get tokens", SmTheme.MAGENTA)
	_store_btn.visible = false
	_store_btn.pressed.connect(func():
		_hide()
		GameFlow.to_state(GameFlow.State.STORE))
	buttons.add_child(_store_btn)

	_cancel_btn = SmTheme.make_button("Cancel", SmTheme.MUTED)
	_cancel_btn.pressed.connect(cancel)
	buttons.add_child(_cancel_btn)

	_confirm_btn = SmTheme.make_button("Unlock", SmTheme.GREEN, true)
	_confirm_btn.pressed.connect(func(): await confirm())
	buttons.add_child(_confirm_btn)
