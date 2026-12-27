# WalletScreen (State.WALLET) — the player/artist token wallet (SPEC §10).
#
# Shows the SERVER-AUTHORITATIVE balances via the `Economy` service: unlock and
# upload tokens each as a BalancePill (free vs purchased kept separate — SPEC
# §10), plus any durable entitlements (e.g. Super Upload). A "Get more" button
# routes to the Store. The client never computes a balance — it renders what the
# server returned.
extends Control

var _pills: VBoxContainer = null
var _entitlements: VBoxContainer = null
var _status: Label = null
var _built: bool = false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()
	# Live-update when the authoritative wallet changes (a server-verified grant
	# or unlock folds a fresh balance into the Economy cache — SPEC §10).
	if not Economy.wallet_changed.is_connected(_on_wallet_changed):
		Economy.wallet_changed.connect(_on_wallet_changed)
	await refresh()

func _on_wallet_changed(wallet) -> void:
	_render(wallet)

func refresh() -> void:
	_ensure_built()
	var wallet = await Economy.refresh_wallet()
	_render(wallet)

func _render(wallet) -> void:
	_ensure_built()
	for c in _pills.get_children():
		c.queue_free()
	for c in _entitlements.get_children():
		c.queue_free()
	if wallet == null:
		_status.text = "Sign in to see your wallet."
		_status.visible = true
		return
	_status.visible = false
	var unlock_pill := BalancePill.new()
	unlock_pill.bind_balance(wallet.unlock, "UNLOCK TOKENS")
	_pills.add_child(unlock_pill)
	var upload_pill := BalancePill.new()
	upload_pill.bind_balance(wallet.upload, "UPLOAD TOKENS")
	_pills.add_child(upload_pill)

	if wallet.entitlements.is_empty():
		_entitlements.add_child(SmTheme.make_label("No entitlements yet.", SmTheme.SIZE_LABEL, SmTheme.MUTED))
	else:
		for e in wallet.entitlements:
			var txt := "%s%s" % [str(e.entitlement).capitalize(), ("  ✓" if e.active else "")]
			_entitlements.add_child(SmTheme.make_label(txt, SmTheme.SIZE_BODY, SmTheme.GREEN if e.active else SmTheme.MUTED))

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

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 56)
	margin.add_theme_constant_override("margin_right", 56)
	margin.add_theme_constant_override("margin_top", 80 + int(SmSafeArea.top()))
	margin.add_theme_constant_override("margin_bottom", 80)
	add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 24)
	margin.add_child(col)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	col.add_child(header)
	var back := SmTheme.make_button("‹ Back", SmTheme.MUTED)
	back.pressed.connect(func(): GameFlow.to_state(GameFlow.State.WORLD_BOARD))
	header.add_child(back)
	var title := SmTheme.make_label("WALLET", SmTheme.SIZE_TITLE, SmTheme.VIOLET)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	header.add_child(title)

	_pills = VBoxContainer.new()
	_pills.add_theme_constant_override("separation", 16)
	col.add_child(_pills)

	col.add_child(SmTheme.make_label("ENTITLEMENTS", SmTheme.SIZE_LABEL, SmTheme.MUTED))
	_entitlements = VBoxContainer.new()
	_entitlements.add_theme_constant_override("separation", 8)
	col.add_child(_entitlements)

	var store_btn := SmTheme.make_button("Get more tokens", SmTheme.MAGENTA, true)
	store_btn.pressed.connect(func(): GameFlow.to_state(GameFlow.State.STORE))
	col.add_child(store_btn)

	_status = SmTheme.make_label("Loading…", SmTheme.SIZE_BODY, SmTheme.MUTED)
	col.add_child(_status)
