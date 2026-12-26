# CatalogScreen (State.DISCOVER) — song discovery / browse (SPEC §2A, §8).
#
# Phase-3 game-side CATALOG UI. Lists catalog "song cards" (cover, title, artist,
# duration, difficulty availability, unlock status, popularity, preview) from the
# `Catalog` service (which talks to the API, or the labelled OFFLINE/FIXTURE
# backend). Full discovery toolbar: free-text search, genre + difficulty filters,
# free-to-unlock + my-unlocks toggles, and a sort selector (SPEC §8). The list is
# paged (SPEC §20) — an opaque cursor drives "Load more" + near-bottom auto-load.
#
# Tapping a card hands GameFlow the song id (`pending_song_id`) and transitions to
# SONG_DETAIL — mirroring the Phase-2 song-select → PLAYING handoff. The per-card
# Preview control streams the artist's uploaded-master-derived clip via
# `PreviewPlayer` (SPEC §13), tap-to-toggle.
#
# Styled to SPEC §2/§3: deep-midnight background, electric violet/cyan/magenta
# accents, bold type, glass-like panels, high-contrast, phone-first (portrait).
extends Control

var _list: VBoxContainer = null
var _search: LineEdit = null
var _sort: OptionButton = null
var _genre: OptionButton = null
var _difficulty: OptionButton = null
var _free_only: CheckButton = null
var _unlocked_only: CheckButton = null
var _status: Label = null
var _scroll: ScrollContainer = null
var _load_more_btn: Button = null
var _preview: PreviewPlayer = null
var _built: bool = false

# Paging / request state.
var _cursor: String = ""
var _has_more: bool = false
var _loading: bool = false
var _items: Array = []            # Array[CatalogDTO.Song] currently shown
var _known_genres: Array[String] = []  # distinct genres seen (populates the filter)

const _SORTS := [
	["Trending", CatalogDTO.SORT_TRENDING],
	["Newest", CatalogDTO.SORT_NEWEST],
	["Most Played", CatalogDTO.SORT_MOST_PLAYED],
	["Popularity", CatalogDTO.SORT_POPULARITY],
	["Title", CatalogDTO.SORT_TITLE],
	["Artist", CatalogDTO.SORT_ARTIST],
]
const _DIFFS := [
	["All Levels", ""],
	["Easy", Difficulty.EASY],
	["Medium", Difficulty.MEDIUM],
	["Hard", Difficulty.HARD],
]
const _PAGE_LIMIT := 20

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()
	await reload()

# ---------------------------------------------------------------------------
# Nav handoff (public — used by the card tap and the nav smoke test)
# ---------------------------------------------------------------------------
# Hand the chosen song to GameFlow and open its detail screen.
func open_song(song_id: String) -> void:
	if song_id == "":
		return
	if _preview != null:  # don't keep a preview playing across the screen change
		_preview.stop()
	GameFlow.pending_song_id = song_id
	GameFlow.to_state(GameFlow.State.SONG_DETAIL)

# ---------------------------------------------------------------------------
# Query assembly (SPEC §8 search/filter/sort)
# ---------------------------------------------------------------------------
func current_query() -> Dictionary:
	var opts := {"sort": _selected_sort(), "limit": _PAGE_LIMIT}
	if _search != null and _search.text.strip_edges() != "":
		opts["q"] = _search.text.strip_edges()
	var g := _selected_genre()
	if g != "":
		opts["genre"] = g
	var d := _selected_difficulty()
	if d != "":
		opts["difficulty"] = d
	if _free_only != null and _free_only.button_pressed:
		opts["free_to_unlock"] = true
	if _unlocked_only != null and _unlocked_only.button_pressed:
		opts["unlocked"] = true
	return opts

# ---------------------------------------------------------------------------
# Data load / paging
# ---------------------------------------------------------------------------
# First page (or re-query after a filter/search/sort change): resets the list.
func reload() -> void:
	_ensure_built()
	if _loading:
		return
	_loading = true
	_cursor = ""
	_status.text = "Loading…"
	_status.visible = true
	var page = await Catalog.fetch_page(current_query())
	_loading = false
	bind_page(page, true)

# Append the next page using the stored cursor (SPEC §20 pagination).
func load_more() -> void:
	_ensure_built()
	if _loading or not _has_more:
		return
	_loading = true
	var opts := current_query()
	opts["cursor"] = _cursor
	var page = await Catalog.fetch_page(opts)
	_loading = false
	bind_page(page, false)

# Render a ListPage. `replace` clears the list first (new query); otherwise the
# page is appended (load-more / infinite scroll). Public so the headless smoke
# test can bind a fixture/synthetic response without a live socket.
func bind_page(page, replace: bool = true) -> void:
	_ensure_built()
	if replace:
		_clear_cards()
		_items.clear()
	if page == null:
		if _items.is_empty():
			_status.text = "Couldn't reach the catalog. Check your connection."
			_status.visible = true
		_set_more("", false)
		return
	for song in page.items:
		_items.append(song)
		var card := SongCard.new()
		card.bind(song)
		card.selected.connect(open_song)
		card.preview_requested.connect(_on_preview)
		_list.add_child(card)
	if _items.is_empty():
		_status.text = "No songs match those filters."
		_status.visible = true
	else:
		_status.visible = false
	_set_more(page.next_cursor, page.has_more)
	_register_genres()

# --- inspection helpers (tests + UI) ---------------------------------------
func shown_count() -> int:
	return _items.size()

func shown_song_ids() -> Array:
	var ids: Array = []
	for s in _items:
		ids.append(s.song_id)
	return ids

func has_more() -> bool:
	return _has_more

func is_loading() -> bool:
	return _loading

func preview_player() -> PreviewPlayer:
	_ensure_built()
	return _preview

# --- filter setters (drive the controls; tests + deep-links use them) ------
func set_search_text(text: String) -> void:
	_ensure_built()
	_search.text = text

func set_sort(sort_value: String) -> void:
	_ensure_built()
	for i in _SORTS.size():
		if _SORTS[i][1] == sort_value:
			_sort.selected = i
			return

func set_difficulty_filter(diff_value: String) -> void:
	_ensure_built()
	for i in _DIFFS.size():
		if _DIFFS[i][1] == diff_value:
			_difficulty.selected = i
			return

func set_genre_filter(genre_value: String) -> void:
	_ensure_built()
	for i in _genre.item_count:
		if _genre.get_item_metadata(i) == genre_value:
			_genre.selected = i
			return

func set_free_only(on: bool) -> void:
	_ensure_built()
	_free_only.button_pressed = on

func set_unlocked_only(on: bool) -> void:
	_ensure_built()
	_unlocked_only.button_pressed = on

# ---------------------------------------------------------------------------
# Preview (artist master-derived clip — SPEC §13)
# ---------------------------------------------------------------------------
func _on_preview(song_id: String) -> void:
	var p = await Catalog.fetch_preview(song_id)
	await _preview.toggle(song_id, p)

# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------
func _selected_sort() -> String:
	if _sort == null:
		return CatalogDTO.SORT_TRENDING
	return _SORTS[_sort.selected][1]

func _selected_difficulty() -> String:
	if _difficulty == null:
		return ""
	return _DIFFS[_difficulty.selected][1]

func _selected_genre() -> String:
	if _genre == null or _genre.selected < 0:
		return ""
	var meta = _genre.get_item_metadata(_genre.selected)
	return str(meta) if meta != null else ""

func _set_more(cursor, more: bool) -> void:
	_cursor = str(cursor)
	_has_more = more and _cursor != ""
	if _load_more_btn != null:
		_load_more_btn.visible = _has_more

func _clear_cards() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.free()

# Collect distinct genres from the loaded items into the genre filter (keeps the
# current selection). Server-provided genres only — the client never invents them.
func _register_genres() -> void:
	if _genre == null:
		return
	var changed := false
	for s in _items:
		var g := str(s.genre)
		if g != "" and not _known_genres.has(g):
			_known_genres.append(g)
			changed = true
	if not changed:
		return
	_known_genres.sort()
	var keep := _selected_genre()
	_genre.clear()
	_genre.add_item("All Genres")
	_genre.set_item_metadata(0, "")
	for g in _known_genres:
		_genre.add_item(g.capitalize())
		_genre.set_item_metadata(_genre.item_count - 1, g)
	set_genre_filter(keep)

func _on_scrolled(_value: float) -> void:
	if not _has_more or _loading or _scroll == null:
		return
	var bar := _scroll.get_v_scroll_bar()
	if bar == null:
		return
	# Within ~1.5 viewport-heights of the bottom → fetch the next page.
	var threshold: float = bar.max_value - _scroll.size.y * 1.5
	if bar.value >= threshold:
		await load_more()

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

	_preview = PreviewPlayer.new()
	_preview.name = "PreviewPlayer"
	add_child(_preview)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 48)
	margin.add_theme_constant_override("margin_right", 48)
	margin.add_theme_constant_override("margin_top", 72)
	margin.add_theme_constant_override("margin_bottom", 72)
	add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 20)
	margin.add_child(col)

	# Header: title + wallet/store nav.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	col.add_child(header)
	var title := SmTheme.make_label("DISCOVER", SmTheme.SIZE_TITLE, SmTheme.CYAN)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var wallet_btn := SmTheme.make_button("Wallet", SmTheme.VIOLET)
	wallet_btn.pressed.connect(func(): GameFlow.to_state(GameFlow.State.WALLET))
	header.add_child(wallet_btn)
	var store_btn := SmTheme.make_button("Store", SmTheme.MAGENTA)
	store_btn.pressed.connect(func(): GameFlow.to_state(GameFlow.State.STORE))
	header.add_child(store_btn)
	# Settings → the self-contained hub (visualizer palette, accessibility, and
	# Account & Privacy / account deletion — SPEC §14/§15, Apple 5.1.1(v)). This is
	# the in-app path the App-Review notes point reviewers to for deletion.
	var settings_btn := SmTheme.make_button("Settings", SmTheme.CYAN)
	settings_btn.pressed.connect(func(): GameFlow.to_state(GameFlow.State.SETTINGS))
	header.add_child(settings_btn)

	# Search + sort row.
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 16)
	col.add_child(tools)
	_search = LineEdit.new()
	_search.placeholder_text = "Search songs or artists"
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.add_theme_font_size_override("font_size", SmTheme.SIZE_BODY)
	_search.text_submitted.connect(func(_t): await reload())
	tools.add_child(_search)
	_sort = OptionButton.new()
	_sort.add_theme_font_size_override("font_size", SmTheme.SIZE_LABEL)
	for entry in _SORTS:
		_sort.add_item(entry[0])
	_sort.item_selected.connect(func(_i): await reload())
	tools.add_child(_sort)

	# Filter row: genre, difficulty, free-to-unlock, my-unlocks (SPEC §8).
	var filters := HBoxContainer.new()
	filters.add_theme_constant_override("separation", 16)
	col.add_child(filters)
	_genre = OptionButton.new()
	_genre.add_theme_font_size_override("font_size", SmTheme.SIZE_LABEL)
	_genre.add_item("All Genres")
	_genre.set_item_metadata(0, "")
	_genre.item_selected.connect(func(_i): await reload())
	filters.add_child(_genre)
	_difficulty = OptionButton.new()
	_difficulty.add_theme_font_size_override("font_size", SmTheme.SIZE_LABEL)
	for entry in _DIFFS:
		_difficulty.add_item(entry[0])
	_difficulty.item_selected.connect(func(_i): await reload())
	filters.add_child(_difficulty)
	_free_only = CheckButton.new()
	_free_only.text = "Free to unlock"
	_free_only.add_theme_font_size_override("font_size", SmTheme.SIZE_LABEL)
	_free_only.add_theme_color_override("font_color", SmTheme.MUTED)
	_free_only.toggled.connect(func(_on): await reload())
	filters.add_child(_free_only)
	_unlocked_only = CheckButton.new()
	_unlocked_only.text = "My unlocks"
	_unlocked_only.add_theme_font_size_override("font_size", SmTheme.SIZE_LABEL)
	_unlocked_only.add_theme_color_override("font_color", SmTheme.MUTED)
	_unlocked_only.toggled.connect(func(_on): await reload())
	filters.add_child(_unlocked_only)

	_status = SmTheme.make_label("Loading…", SmTheme.SIZE_BODY, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(_status)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(_scroll)
	var scroll_col := VBoxContainer.new()
	scroll_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll_col.add_theme_constant_override("separation", 16)
	_scroll.add_child(scroll_col)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 16)
	scroll_col.add_child(_list)

	_load_more_btn = SmTheme.make_button("Load more", SmTheme.CYAN)
	_load_more_btn.visible = false
	_load_more_btn.pressed.connect(func(): await load_more())
	scroll_col.add_child(_load_more_btn)

	var sb := _scroll.get_v_scroll_bar()
	if sb != null:
		sb.value_changed.connect(_on_scrolled)
