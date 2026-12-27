# StoreScreen (State.STORE) — the Apple IAP store (SPEC §10).
#
# Lists purchasable products from the `Economy` service (token packs + the
# $19.99 Super Upload entitlement) as BuyButtons. Tapping Buy runs the purchase
# through the StoreProvider seam → server-side verification (Economy.purchase);
# the SERVER decides success, never the client. All purchases are Apple IAP ONLY
# (SPEC §10) — this screen offers no crypto/external path. When the active
# provider can't make a real purchase (no StoreKit / offline), the buttons are
# disabled with a clear note, so a purchase is never faked as success.
extends Control

var _list: VBoxContainer = null
var _status: Label = null
var _balance_pill: BalancePill = null
var _built: bool = false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()
	await load_products()
	await refresh_balance()

func load_products() -> void:
	_ensure_built()
	var catalog = await Economy.load_store()
	_render(catalog)

# Reflect the SERVER-AUTHORITATIVE wallet so the player sees their real balance
# next to the products — and so it updates after a server-verified grant. The
# client never computes this number (SPEC §10).
func refresh_balance() -> void:
	_ensure_built()
	var wallet = await Economy.refresh_wallet()
	if wallet == null:
		_balance_pill.visible = false
		return
	_balance_pill.visible = true
	_balance_pill.bind_balance(wallet.unlock, "UNLOCK TOKENS")

func _render(catalog) -> void:
	_ensure_built()
	for c in _list.get_children():
		c.queue_free()
	if catalog == null:
		_status.text = "Store unavailable right now."
		_status.visible = true
		return
	_status.visible = false
	# Reflects whether a purchase can actually be started: the real StoreKit path
	# on device, or the labelled dev/sandbox provider in local dev (SPEC §10).
	var available := Economy.can_purchase()
	for product in catalog.products:
		if not product.active:
			continue
		var bb := BuyButton.new()
		bb.bind_product(product, available)
		bb.buy.connect(_on_buy.bind(product))
		_list.add_child(bb)

func _on_buy(_sku: String, product) -> void:
	# Purchase through the seam → server verification. Never trust a client flag.
	var result = await Economy.purchase(product)
	if result != null and result.valid and result.result == StoreDTO.RESULT_GRANTED:
		_status.text = "Purchase applied."
		_status.visible = true
		# The grant was verified server-side — re-read the authoritative wallet.
		await refresh_balance()
	elif result != null and result.result == StoreDTO.RESULT_DUPLICATE:
		_status.text = "Already applied."
		_status.visible = true
		await refresh_balance()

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
	col.add_theme_constant_override("separation", 22)
	margin.add_child(col)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	col.add_child(header)
	var back := SmTheme.make_button("‹ Back", SmTheme.MUTED)
	back.pressed.connect(func(): GameFlow.to_state(GameFlow.State.WORLD_BOARD))
	header.add_child(back)
	var title := SmTheme.make_label("STORE", SmTheme.SIZE_TITLE, SmTheme.MAGENTA)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	header.add_child(title)

	col.add_child(SmTheme.make_label("Purchases are processed by Apple.", SmTheme.SIZE_LABEL, SmTheme.MUTED))

	# Server-authoritative balance, shown so a grant visibly updates it.
	_balance_pill = BalancePill.new()
	_balance_pill.visible = false
	col.add_child(_balance_pill)

	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 16)
	col.add_child(_list)

	_status = SmTheme.make_label("Loading…", SmTheme.SIZE_BODY, SmTheme.MUTED)
	col.add_child(_status)
