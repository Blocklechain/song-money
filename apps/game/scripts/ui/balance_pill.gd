# BalancePill — a pill showing one token kind's balance (SPEC §10).
#
# Displays the authoritative TOTAL prominently with the free/purchased split in a
# smaller line — because the two buckets are tracked separately (free grants vs
# purchased credit — SPEC §10). The value is whatever the server returned; this
# widget never computes a balance.
class_name BalancePill
extends PanelContainer

var _row: VBoxContainer = null
var _title: Label = null
var _total: Label = null
var _split: Label = null
var _accent: Color = SmTheme.CYAN

func _ready() -> void:
	_ensure_built()

func _ensure_built() -> void:
	if _row != null:
		return
	_row = VBoxContainer.new()
	_row.add_theme_constant_override("separation", 2)
	add_child(_row)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	_row.add_child(header)
	_title = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.MUTED)
	_total = SmTheme.make_label("0", SmTheme.SIZE_HEADING, SmTheme.TEXT)
	header.add_child(_title)
	header.add_child(_total)
	_split = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.MUTED)
	_row.add_child(_split)
	add_theme_stylebox_override("panel", SmTheme.pill_style(_accent))

# Bind from a WalletDTO.Balance. `label` overrides the shown kind name.
func bind_balance(balance, label: String = "") -> void:
	if balance == null:
		bind("TOKENS", 0, 0, 0)
		return
	var shown := label if label != "" else str(balance.kind).to_upper()
	bind(shown, balance.total, balance.free_balance, balance.purchased_balance)

func bind(kind_label: String, total: int, free_balance: int, purchased_balance: int) -> void:
	_ensure_built()
	# Unlock tokens read cyan, upload tokens violet (brand accents, SPEC §3).
	_accent = SmTheme.VIOLET if kind_label.to_lower().begins_with("upload") else SmTheme.CYAN
	_title.text = kind_label
	_total.text = str(total)
	_total.add_theme_color_override("font_color", _accent)
	_split.text = "%d free · %d purchased" % [free_balance, purchased_balance]
	add_theme_stylebox_override("panel", SmTheme.pill_style(_accent))
