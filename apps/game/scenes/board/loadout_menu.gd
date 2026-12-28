# LoadoutMenu — the player's loadout screen, opened from the board's "Character"
# button. Two choosers: the CHARACTER (token skin) and the DICE type. Each shows
# every item in the catalog; unlocked ones equip on tap, locked ones reveal their
# unlock requirement. Emits a signal when an item is equipped and when closed; the
# board applies the change (re-skins the token / swaps the dice) and persists it.
class_name LoadoutMenu
extends Control

signal skin_chosen(id: String)
signal dice_chosen(id: String)
signal closed

var _state                      # BoardState
var _skin_cards := {}           # id -> Button
var _dice_cards := {}           # id -> Button
var _status: Label

const PANEL_BG := Color("#171429")
const CARD_BG := Color("#241f3d")
const CARD_SEL := Color("#2d6cdf")
const INK := Color("#eef0ff")
const SUB := Color("#9f93c9")
const GOLD := Color("#ffd166")

func open(state) -> void:
	_state = state
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	# Dim scrim — tap outside the panel to close.
	var scrim := ColorRect.new()
	scrim.color = Color(0, 0, 0, 0.6)
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	scrim.gui_input.connect(_on_scrim_input)
	add_child(scrim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(720, 0)
	var psb := StyleBoxFlat.new()
	psb.bg_color = PANEL_BG
	psb.set_corner_radius_all(28)
	psb.set_content_margin_all(26)
	psb.border_color = Color("#3a2f66")
	psb.set_border_width_all(2)
	panel.add_theme_stylebox_override("panel", psb)
	center.add_child(panel)

	# A scroll wrapper so the (now larger) character + dice catalogs never overflow
	# on a short screen.
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 900)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 16)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(col)

	# Header
	var head := HBoxContainer.new()
	var title := _label("Loadout", 44, GOLD, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close_btn := Button.new()
	close_btn.text = "✕"
	close_btn.add_theme_font_size_override("font_size", 34)
	close_btn.flat = true
	close_btn.pressed.connect(_close)
	head.add_child(close_btn)
	col.add_child(head)

	_status = _label("Tap to equip.", 24, SUB)
	col.add_child(_status)

	# CHARACTER
	col.add_child(_section("CHARACTER"))
	var skins_grid := _grid()
	col.add_child(skins_grid)
	for s in CharacterSkins.CATALOG:
		var card := _make_card(String(s.id), String(s.name), String(s.unlock),
			_state.is_skin_unlocked(s.id), _state.selected_skin == String(s.id),
			Color(String(s.glow)), _on_skin_tap)
		_skin_cards[String(s.id)] = card
		skins_grid.add_child(card)

	# DICE
	col.add_child(_section("DICE"))
	var dice_grid := _grid()
	col.add_child(dice_grid)
	for d in DiceTypes.CATALOG:
		var sub := "%s  ·  %s" % [String(d.desc), String(d.unlock)] if not _state.is_dice_unlocked(d.id) else String(d.desc)
		var card2 := _make_card(String(d.id), String(d.name), sub,
			_state.is_dice_unlocked(d.id), _state.selected_dice == String(d.id),
			DiceTypes.glow_for(String(d.id)), _on_dice_tap)
		_dice_cards[String(d.id)] = card2
		dice_grid.add_child(card2)

# --- cards -----------------------------------------------------------------
func _make_card(id: String, name: String, sub: String, unlocked: bool, equipped: bool,
		accent: Color, cb: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(320, 92)
	b.clip_text = false
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var lock := "" if unlocked else "🔒 "
	var tick := "  ✓" if equipped else ""
	b.text = "%s%s%s\n%s" % [lock, name, tick, sub]
	b.add_theme_font_size_override("font_size", 26)
	b.add_theme_color_override("font_color", INK if unlocked else SUB)
	_style_card(b, equipped, unlocked, accent)
	b.pressed.connect(cb.bind(id))
	return b

func _style_card(b: Button, equipped: bool, unlocked: bool, accent: Color) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = CARD_SEL if equipped else CARD_BG
	sb.set_corner_radius_all(18)
	sb.set_content_margin_all(14)
	sb.content_margin_left = 20
	# A left accent stripe in the item's own colour.
	sb.border_color = accent if unlocked else Color(accent.r, accent.g, accent.b, 0.4)
	sb.border_width_left = 8
	if equipped:
		sb.set_border_width_all(3)
		sb.border_width_left = 8
		sb.border_color = GOLD
	b.add_theme_stylebox_override("normal", sb)
	var hov := sb.duplicate() as StyleBoxFlat
	hov.bg_color = (CARD_SEL if equipped else CARD_BG).lightened(0.08)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	b.modulate = Color.WHITE if unlocked else Color(1, 1, 1, 0.75)

# --- taps ------------------------------------------------------------------
func _on_skin_tap(id: String) -> void:
	if not _state.is_skin_unlocked(id):
		_status.text = "%s — %s" % [CharacterSkins.by_id(id).name, CharacterSkins.by_id(id).unlock]
		return
	_state.select_skin(id)
	skin_chosen.emit(id)
	_restyle(_skin_cards, _state.selected_skin, func(x): return Color(String(CharacterSkins.by_id(x).glow)), func(x): return _state.is_skin_unlocked(x))
	_status.text = "Character: %s" % CharacterSkins.by_id(id).name

func _on_dice_tap(id: String) -> void:
	if not _state.is_dice_unlocked(id):
		_status.text = "%s — %s" % [DiceTypes.by_id(id).name, DiceTypes.by_id(id).unlock]
		return
	_state.select_dice(id)
	dice_chosen.emit(id)
	_restyle(_dice_cards, _state.selected_dice, func(x): return DiceTypes.glow_for(x), func(x): return _state.is_dice_unlocked(x))
	_status.text = "Dice: %s — %s" % [DiceTypes.by_id(id).name, DiceTypes.by_id(id).desc]

func _restyle(cards: Dictionary, selected: String, accent_of: Callable, unlocked_of: Callable) -> void:
	for id in cards:
		var b: Button = cards[id]
		var eq: bool = String(id) == selected
		var unlocked: bool = bool(unlocked_of.call(id))
		_style_card(b, eq, unlocked, accent_of.call(id))
		# refresh the ✓ marker in the text (first line)
		var lines := b.text.split("\n")
		if lines.size() >= 1:
			var first := String(lines[0]).replace("  ✓", "")
			lines[0] = first + ("  ✓" if eq else "")
			b.text = "\n".join(lines)

# --- helpers ---------------------------------------------------------------
func _section(text: String) -> Label:
	return _label(text, 22, GOLD, true)

func _grid() -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 12)
	g.add_theme_constant_override("v_separation", 12)
	return g

func _label(text: String, size: int, color: Color, bold := false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

func _on_scrim_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton and ev.pressed:
		_close()

func _close() -> void:
	closed.emit()
	queue_free()
