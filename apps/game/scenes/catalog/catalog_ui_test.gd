# catalog_ui_test.gd — the Phase-3 CATALOG UI acceptance (SPEC §2A, §8, §23),
# driven in OFFLINE/FIXTURE mode with FREE-GRANT tokens (no real purchase).
#
# Covers:
#   * the catalog scene builds, binds the fixture catalog response into song cards;
#   * search / genre / difficulty / free-to-unlock filters narrow the list;
#   * the paged list appends a second page by cursor (infinite/paged — SPEC §20);
#   * the full card → detail → (unlock | play) routing resolves: a LOCKED song
#     cannot start gameplay, an unlock spends one free token, and an UNLOCKED song
#     hands the chosen difficulty to the Phase-2 gameplay loop (pending_difficulty
#     → PLAYING).
extends TestBase

const CATALOG := "res://scenes/catalog/catalog.tscn"
const DETAIL := "res://scenes/catalog/song_detail.tscn"

const NEON := "11111111-1111-4111-8111-111111111111"       # synthwave, hot, 3 charts
const MIDNIGHT := "22222222-2222-4222-8222-222222222222"   # lofi, free_to_unlock
const AFTERGLOW := "33333333-3333-4333-8333-333333333333"  # house, 3 charts

var _prior_state: int = GameFlow.State.BOOT

func before_each() -> void:
	_prior_state = GameFlow.state
	Api.set_offline(true)
	Api.offline_backend().reset()
	Api._clear_session()
	Economy._wallet = null
	Economy._unlocked.clear()
	GameFlow.pending_song_id = ""
	GameFlow.pending_difficulty = ""

func after_each() -> void:
	Api._clear_session()
	Api.set_offline(false)
	GameFlow.pending_song_id = ""
	GameFlow.pending_difficulty = ""
	GameFlow.to_state(_prior_state)

# --- browse / bind ---------------------------------------------------------
func test_catalog_binds_fixture_response() -> void:
	var cat = load(CATALOG).instantiate()
	await cat.reload()
	assert_eq(cat.shown_count(), 3, "the three fixture songs rendered as cards")
	# Default sort is trending → popularity score desc (Neon 88, Afterglow 74, Midnight 61).
	assert_eq(cat.shown_song_ids()[0], NEON, "trending orders by popularity")
	# Each card is a SongCard composed by the catalog screen.
	assert_true(cat._list.get_child(0) is SongCard, "cards are SongCard nodes")
	cat.free()

# --- filters (SPEC §8) -----------------------------------------------------
func test_search_filter() -> void:
	var cat = load(CATALOG).instantiate()
	cat.set_search_text("midnight")
	await cat.reload()
	assert_eq(cat.shown_count(), 1)
	assert_eq(cat.shown_song_ids()[0], MIDNIGHT)
	cat.free()

func test_difficulty_filter() -> void:
	var cat = load(CATALOG).instantiate()
	await cat.reload()
	cat.set_difficulty_filter(Difficulty.HARD)
	await cat.reload()
	assert_eq(cat.shown_count(), 2, "only songs with a published HARD chart")
	var ids = cat.shown_song_ids()
	assert_true(ids.has(NEON) and ids.has(AFTERGLOW))
	cat.free()

func test_free_to_unlock_filter() -> void:
	var cat = load(CATALOG).instantiate()
	cat.set_free_only(true)
	await cat.reload()
	assert_eq(cat.shown_count(), 1, "only songs inside a free-unlock window")
	assert_eq(cat.shown_song_ids()[0], MIDNIGHT)
	cat.free()

func test_genre_filter() -> void:
	var cat = load(CATALOG).instantiate()
	await cat.reload()          # first page registers the distinct genres
	cat.set_genre_filter("lofi")
	await cat.reload()
	assert_eq(cat.shown_count(), 1)
	assert_eq(cat.shown_song_ids()[0], MIDNIGHT)
	cat.free()

func test_sort_by_title() -> void:
	var cat = load(CATALOG).instantiate()
	cat.set_sort(CatalogDTO.SORT_TITLE)
	await cat.reload()
	# Afterglow, Midnight Drive, Neon Pulse.
	assert_eq(cat.shown_song_ids()[0], AFTERGLOW, "title sort is alphabetical")
	cat.free()

# --- paging (infinite / paged list — SPEC §20) -----------------------------
func _song(id: String, title: String, score: int):
	return CatalogDTO.Song.from_dict({
		"song_id": id, "title": title,
		"artist": {"display_name": "Artist"},
		"difficulties": ["easy"],
		"popularity": {"tier": "new", "score": score},
		"unlock": {"unlocked": false},
	})

func test_paged_list_appends_by_cursor() -> void:
	var cat = load(CATALOG).instantiate()
	var page_a = CatalogDTO.ListPage.new()
	page_a.items = [_song("a", "A", 10), _song("b", "B", 9), _song("c", "C", 8)]
	page_a.next_cursor = "cursor-2"
	page_a.has_more = true
	cat.bind_page(page_a, true)
	assert_eq(cat.shown_count(), 3, "first page bound")
	assert_true(cat.has_more(), "a cursor means more pages are available")

	var page_b = CatalogDTO.ListPage.new()
	page_b.items = [_song("d", "D", 7), _song("e", "E", 6)]
	page_b.next_cursor = ""
	page_b.has_more = false
	cat.bind_page(page_b, false)  # append (not replace)
	assert_eq(cat.shown_count(), 5, "second page appended onto the first")
	assert_false(cat.has_more(), "no cursor → end of the list")
	cat.free()

func test_empty_result_shows_message() -> void:
	var cat = load(CATALOG).instantiate()
	cat.set_search_text("no-such-song-xyz")
	await cat.reload()
	assert_eq(cat.shown_count(), 0, "no matches")
	cat.free()

# --- full routing: card → detail → (unlock | play) -------------------------
func test_card_to_detail_to_unlock_then_play() -> void:
	await Api.sign_in("dev_player", "pw_123456")  # 100 free unlock tokens
	var cat = load(CATALOG).instantiate()
	await cat.reload()
	var first_id: String = cat.shown_song_ids()[0]

	# Tap the card → routes through the catalog's own open_song handler.
	var card = cat._list.get_child(0)
	card.selected.emit(first_id)
	assert_eq(GameFlow.pending_song_id, first_id, "card handed the song to GameFlow")
	assert_eq(GameFlow.state, GameFlow.State.SONG_DETAIL, "routed to the detail screen")

	# Open the detail screen for that song.
	var detail = load(DETAIL).instantiate()
	await detail.load_song(first_id)
	assert_not_null(detail.detail(), "detail loaded")
	assert_false(detail.is_unlocked(), "the fixture song starts LOCKED")

	# LOCKED → play is a no-op; gameplay must not start.
	detail.play(Difficulty.EASY)
	assert_eq(GameFlow.pending_difficulty, "", "a locked song cannot start gameplay")
	assert_eq(GameFlow.state, GameFlow.State.SONG_DETAIL, "still on the detail screen")

	# Unlock spends ONE free token server-side (permanent, idempotent — SPEC §10).
	await detail.unlock()
	assert_true(detail.is_unlocked(), "unlock flipped the song to owned")
	assert_true(Economy.is_unlocked(first_id), "economy cached the unlock")

	# UNLOCKED → choosing a difficulty hands off to the Phase-2 gameplay loop.
	detail.play(Difficulty.EASY)
	assert_eq(GameFlow.pending_difficulty, Difficulty.EASY, "difficulty handed off")
	assert_eq(GameFlow.state, GameFlow.State.PLAYING, "routed into PLAYING (Phase-2)")

	cat.free()
	detail.free()

func test_locked_song_routes_to_unlock_action() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	var detail = load(DETAIL).instantiate()
	await detail.load_song(AFTERGLOW)
	assert_false(detail.is_unlocked())
	# The detail presents an Unlock action (not Play) while locked; exercising the
	# action unlocks the song permanently.
	await detail.unlock()
	assert_true(detail.is_unlocked(), "unlock action resolved")
	detail.free()

# The locked Unlock action opens the confirm-before-spend modal and spends ONLY
# on Confirm — never on opening (SPEC §10 confirm-before-spend).
func test_unlock_action_shows_confirm_modal_and_spends_only_on_confirm() -> void:
	await Api.sign_in("dev_player", "pw_123456")  # 100 free unlock tokens
	var detail = load(DETAIL).instantiate()
	await detail.load_song(AFTERGLOW)
	assert_false(detail.is_unlocked(), "fixture song starts LOCKED")

	# Requesting unlock opens the confirm modal — NOTHING is spent yet.
	await detail.request_unlock()
	var dlg = detail.unlock_dialog()
	assert_not_null(dlg, "detail owns the confirm dialog")
	assert_true(dlg.visible, "confirm modal shown before any spend")
	assert_not_null(dlg._balance, "modal read the server wallet")
	assert_eq(dlg._balance.total, 100, "modal shows the SERVER balance + 1-token cost")
	assert_eq(Api.offline_backend().unlock_token_balance(), 100, "opening the modal spends nothing")
	assert_false(detail.is_unlocked(), "song stays locked until Confirm")

	# Confirm spends exactly one token and flips the detail to unlocked.
	await dlg.confirm()
	assert_eq(Api.offline_backend().unlock_token_balance(), 99, "exactly one token spent on Confirm")
	assert_true(Api.offline_backend().is_unlocked(AFTERGLOW), "unlock recorded server-side")
	assert_true(detail.is_unlocked(), "detail reflects the server-confirmed unlock")
	detail.free()

# --- preview routing (artist master clip — SPEC §13) -----------------------
func test_preview_fetch_is_wired() -> void:
	var cat = load(CATALOG).instantiate()
	await cat.reload()
	var pp: PreviewPlayer = cat.preview_player()
	assert_not_null(pp, "the catalog owns a PreviewPlayer")
	var reason := {"v": ""}
	pp.preview_unavailable.connect(func(_id, r): reason["v"] = r)
	# The card's Preview control routes to the catalog's handler, which fetches the
	# preview reference and hands it to the player. Offline the fixture URL is a
	# non-streamable placeholder → reported honestly, never faked.
	await cat._on_preview(NEON)
	assert_false(pp.is_playing(), "offline fixture preview is not fabricated as audio")
	assert_eq(reason["v"], "unstreamable_scheme")
	cat.free()
