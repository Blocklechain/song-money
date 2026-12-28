# CollectionMenu — the player's card collection, opened from the board. Shows the
# unopened card-pack count with an "Open Pack" button (grants generated-song cards
# via CardPacks), then every owned card (Emblade challenge cards + generated-song
# cards) with a Replay action that re-launches that song for a tapering coin/dice
# reward. Mirrors LoadoutMenu's structure (scrim + centered panel + scroll) so it
# stays headless-safe and consistent. The board applies replays + persists.
class_name CollectionMenu
extends Control

signal replay_requested(id: String)
signal packs_opened(ids: Array)
signal closed

var _state                      # BoardState
var _status: Label
var _packs_label: Label
var _list: VBoxContainer

const PANEL_BG := Color("#171429")
const CARD_BG := Color("#241f3d")
const INK := Color("#eef0ff")
const SUB := Color("#9f93c9")
const GOLD := Color("#ffd166")
const EMBLADE := Color("#ff3b7b")

func open(state) -> void:
	_state = state
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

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
	panel.custom_minimum_size = Vector2(760, 0)
	var psb := StyleBoxFlat.new()
	psb.bg_color = PANEL_BG
	psb.set_corner_radius_all(28)
	psb.set_content_margin_all(26)
	psb.border_color = Color("#3a2f66")
	psb.set_border_width_all(2)
	panel.add_theme_stylebox_override("panel", psb)
	center.add_child(panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	panel.add_child(col)

	var head := HBoxContainer.new()
	var title := _label("Collection", 44, GOLD, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close_btn := Button.new()
	close_btn.text = "✕"
	close_btn.add_theme_font_size_override("font_size", 34)
	close_btn.flat = true
	close_btn.pressed.connect(_close)
	head.add_child(close_btn)
	col.add_child(head)

	# Card-pack row.
	var pack_row := HBoxContainer.new()
	pack_row.add_theme_constant_override("separation", 16)
	_packs_label = _label("", 30, GOLD)
	_packs_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pack_row.add_child(_packs_label)
	var open_btn := _text_button("Open Pack", GOLD)
	open_btn.pressed.connect(_on_open_pack)
	pack_row.add_child(open_btn)
	col.add_child(pack_row)

	_status = _label("", 24, SUB)
	col.add_child(_status)

	# Scrolling card list (so a big collection never overflows the panel).
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 760)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 10)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)

	_rebuild()

func _rebuild() -> void:
	for c in _list.get_children():
		c.queue_free()
	_packs_label.text = "🎴 Card packs: %d" % _state.card_packs
	if _state.owned_cards.is_empty():
		_list.add_child(_label("No cards yet — beat an Emblade's Challenge or open a pack!", 24, SUB))
		return
	for id in _state.owned_cards:
		_list.add_child(_card_row(String(id)))

func _card_row(id: String) -> Control:
	var is_emblade := id.begins_with("emblade_")
	var title := EmbladeSongs.title_for(id) if is_emblade else GeneratedCards.title_for(id)
	var accent := EMBLADE if is_emblade else Color("#4cc9f0")

	var row := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = CARD_BG
	sb.set_corner_radius_all(16)
	sb.set_content_margin_all(14)
	sb.border_color = accent
	sb.border_width_left = 8
	row.add_theme_stylebox_override("panel", sb)

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	row.add_child(h)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tag := "★ EMBLADE" if is_emblade else "GENERATED"
	var name_lbl := _label("%s" % title, 28, INK)
	var sub_lbl := _label("%s · played %d×" % [tag, _state.card_play_count(id)], 20, SUB)
	box.add_child(name_lbl)
	box.add_child(sub_lbl)
	h.add_child(box)

	var play := _text_button("▶ Replay", accent, Vector2(220, 84))
	play.pressed.connect(func(): _on_replay(id))
	h.add_child(play)
	return row

func _on_replay(id: String) -> void:
	replay_requested.emit(id)
	_close()

func _on_open_pack() -> void:
	if _state.card_packs <= 0:
		_status.text = "No card packs — earn them from challenges, boards + the weekly leaderboard."
		return
	if not _state.spend_pack():
		return
	# Seed the opening by how many cards are already owned + packs left, so repeated
	# opens vary. (Math.random-free; deterministic given state.)
	var pack_seed: int = int(_state.owned_cards.size()) * 2659 + int(_state.card_packs) * 97 + 13
	var got := CardPacks.open(CardPacks.DEFAULT_KIND, pack_seed, _state.owned_cards)
	var newly: Array = []
	for cid in got:
		if _state.unlock_card(cid):
			newly.append(cid)
	packs_opened.emit(newly)
	if newly.is_empty():
		_status.text = "Pack opened — all duplicates this time!"
	else:
		var names: Array = []
		for cid in newly:
			names.append(GeneratedCards.title_for(cid))
		_status.text = "Unlocked %d: %s" % [newly.size(), ", ".join(names)]
	_rebuild()

# --- helpers ---------------------------------------------------------------
func _label(text: String, size: int, color: Color, bold := false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l

func _text_button(text: String, color: Color, size := Vector2(240, 88)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = size
	b.add_theme_font_size_override("font_size", 28)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color.r, color.g, color.b, 0.9)
	sb.set_corner_radius_all(16)
	sb.set_content_margin_all(12)
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate() as StyleBoxFlat
	hover.bg_color = color.lightened(0.15)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.add_theme_color_override("font_color", Color("#15121f"))
	return b

func _on_scrim_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton and ev.pressed:
		_close()

func _close() -> void:
	closed.emit()
	queue_free()
