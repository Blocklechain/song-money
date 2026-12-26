# ui_components_test.gd — binding smoke tests for the shared Phase-3 UI components
# (SPEC §23): song card, balance pill, buy button, locked/unlocked badge. Confirms
# each builds and reflects its bound data without a renderer (nodes are built in
# `bind()`, not only in `_ready`, so this works off-tree).
extends TestBase

func _song() -> CatalogDTO.Song:
	return CatalogDTO.Song.from_dict({
		"song_id": "11111111-1111-4111-8111-111111111111",
		"title": "Neon Pulse",
		"artist": {"artist_id": "a", "display_name": "VIOLET WAVE"},
		"difficulties": ["easy", "medium", "hard"],
		"duration_ms": 184000,
		"preview_url": "fixture://x",
		"popularity": {"tier": "hot", "score": 88, "unique_players": 10},
		"unlock": {"unlocked": false, "source": null, "free_to_unlock": false},
		"visualizer_mode": "bars",
	})

func _product() -> StoreDTO.Product:
	return StoreDTO.Product.from_dict({
		"sku": "unlock_token_10", "apple_product_id": "y", "kind": "unlock", "token_amount": 10,
		"price_usd_cents": 100, "price_display": "$1.00", "title": "10 Unlock Tokens",
		"description": "", "active": true,
	})

func test_song_card_binds() -> void:
	var card := SongCard.new()
	card.bind(_song())
	assert_eq(card._title.text, "Neon Pulse", "card shows the title")
	assert_eq(card._artist.text, "VIOLET WAVE", "card shows the artist")
	assert_true(card.get_child_count() > 0, "card built its layout")
	card.free()

func test_song_card_emits_selected() -> void:
	var card := SongCard.new()
	card.bind(_song())
	var picked := {"id": ""}
	card.selected.connect(func(id): picked["id"] = id)
	card.pressed.emit()  # simulate a tap on the whole card
	assert_eq(picked["id"], "11111111-1111-4111-8111-111111111111", "selected carries the song id")
	card.free()

func test_balance_pill_binds() -> void:
	var pill := BalancePill.new()
	pill.bind("UNLOCK TOKENS", 100, 100, 0)
	assert_eq(pill._total.text, "100", "pill shows the total")
	assert_true(pill._split.text.contains("100 free"), "pill shows free/purchased split")
	pill.free()

func test_balance_pill_from_balance() -> void:
	var pill := BalancePill.new()
	pill.bind_balance(WalletDTO.Balance.from_dict({"kind": "unlock", "free_balance": 7, "purchased_balance": 3, "total": 10}))
	assert_eq(pill._total.text, "10")
	pill.free()

func test_lock_badge_states() -> void:
	var badge := LockBadge.new()
	badge.bind(true, false)
	assert_eq(badge._label.text, "UNLOCKED")
	badge.bind(false, true)
	assert_eq(badge._label.text, "FREE UNLOCK")
	badge.bind(false, false)
	assert_eq(badge._label.text, "LOCKED")
	badge.free()

func test_buy_button_binds_and_emits() -> void:
	var bb := BuyButton.new()
	var got := {"sku": ""}
	bb.buy.connect(func(sku): got["sku"] = sku)
	bb.bind_product(_product(), true)
	assert_true(bb._button.text.contains("$1.00"), "shows StoreKit price")
	assert_false(bb._button.disabled, "available product is buyable")
	bb._button.pressed.emit()
	assert_eq(got["sku"], "unlock_token_10", "buy carries the sku")
	bb.free()

func test_buy_button_disabled_when_unavailable() -> void:
	var bb := BuyButton.new()
	bb.bind_product(_product(), false)
	assert_true(bb._button.disabled, "unavailable → disabled")
	assert_true(bb._note.visible, "shows an unavailable note")
	bb.free()
