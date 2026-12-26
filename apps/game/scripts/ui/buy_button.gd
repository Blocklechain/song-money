# BuyButton — a store product button (SPEC §10). Shows the product title and its
# StoreKit price (`price_display`), and emits `buy(sku)` when tapped. Apple IAP is
# the ONLY purchase path (SPEC §10) — there is no crypto / external option here.
#
# Disabled (with a clear note) when the active StoreProvider cannot make a real
# purchase, so the UI never implies a purchase will succeed when it can't.
class_name BuyButton
extends VBoxContainer

signal buy(sku: String)

var _button: Button = null
var _note: Label = null
var _sku: String = ""

func _ready() -> void:
	_ensure_built()

func _ensure_built() -> void:
	if _button != null:
		return
	add_theme_constant_override("separation", 4)
	_button = SmTheme.make_button("", SmTheme.MAGENTA, true)
	_button.custom_minimum_size = Vector2(0, 92)
	_button.pressed.connect(func(): if _sku != "": buy.emit(_sku))
	add_child(_button)
	_note = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	_note.visible = false
	add_child(_note)

# Bind from a StoreDTO.Product. `available` reflects the StoreProvider: when
# false the button is disabled and a reason is shown.
func bind_product(product, available: bool = true) -> void:
	if product == null:
		return
	_ensure_built()
	_sku = str(product.sku)
	_button.text = "%s   %s" % [str(product.title), str(product.price_display)]
	_set_available(available)

func bind(sku: String, title: String, price_display: String, available: bool = true) -> void:
	_ensure_built()
	_sku = sku
	_button.text = "%s   %s" % [title, price_display]
	_set_available(available)

func _set_available(available: bool) -> void:
	_button.disabled = not available
	if available:
		_note.visible = false
	else:
		_note.text = "Purchases unavailable in this build"
		_note.visible = true
