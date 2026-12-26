# dto_mirror_test.gd — verifies the Phase-3 Godot DTO mirrors deserialise the
# bundled fixtures (shaped exactly like the @songmoney/contracts responses) into
# typed objects with the right field values (SPEC §23). Pure parsing — no network.
extends TestBase

func _load(name: String) -> Dictionary:
	var path := "%s/%s.json" % [ApiConfig.FIXTURES_DIR, name]
	assert_true(FileAccess.file_exists(path), "fixture exists: %s" % path)
	var f := FileAccess.open(path, FileAccess.READ)
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed if parsed is Dictionary else {}

func test_catalog_list_mirror() -> void:
	var page := CatalogDTO.ListPage.from_dict(_load("catalog_list"))
	assert_eq(page.items.size(), 3, "three catalog cards")
	assert_false(page.has_more, "no next cursor (nextCursor null)")
	var first = page.items[0]
	assert_eq(first.song_id, "11111111-1111-4111-8111-111111111111")
	assert_eq(first.title, "Neon Pulse")
	assert_eq(first.artist.display_name, "VIOLET WAVE")
	assert_eq(first.difficulties.size(), 3, "three difficulties")
	assert_eq(first.popularity.tier, "hot")
	assert_eq(first.popularity.score, 88)
	assert_false(first.is_unlocked(), "anonymous caller: not unlocked")
	# Second card is inside a free-unlock window.
	assert_true(page.items[1].unlock.free_to_unlock, "midnight drive is free_to_unlock")

func test_catalog_detail_mirror() -> void:
	var detail := CatalogDTO.SongDetail.from_detail(_load("catalog_detail"))
	assert_eq(detail.title, "Neon Pulse")
	assert_eq(detail.charts.size(), 3, "three published charts")
	var hard = detail.chart_for(Difficulty.HARD)
	assert_not_null(hard, "hard chart available")
	assert_eq(hard.note_count, 540)
	assert_eq(hard.chart_version, 1)
	assert_eq(detail.visualizer.get("mode", ""), "bars")
	assert_eq(detail.external_links.size(), 1, "one external link")
	assert_eq(detail.content_hash.length(), 64, "sha-256 hex content hash")

func test_preview_mirror() -> void:
	var prev := CatalogDTO.SongPreview.from_dict(_load("catalog_preview"))
	assert_eq(prev.content_type, "audio/mpeg")
	assert_eq(prev.duration_ms, 20000)
	assert_eq(prev.expires_at, "", "null expires_at → empty (public CDN URL)")

func test_wallet_mirror() -> void:
	var w := WalletDTO.Wallet.from_dict(_load("wallet"))
	assert_eq(w.unlock.kind, "unlock")
	assert_eq(w.unlock.free_balance, 100)
	assert_eq(w.unlock.purchased_balance, 0)
	assert_eq(w.unlock.total, 100)
	assert_eq(w.upload.total, 10)
	assert_false(w.has_entitlement(WalletDTO.ENTITLEMENT_SUPER_UPLOAD), "no entitlement yet")

func test_unlock_mirror() -> void:
	var r := EconomyDTO.UnlockResult.from_dict(_load("unlock"))
	assert_true(r.unlocked)
	assert_eq(r.source, "token")
	assert_false(r.already_unlocked, "fresh unlock")
	assert_eq(r.unlock_balance.total, 99, "balance after spending one token")

func test_store_mirror() -> void:
	var cat := StoreDTO.StoreCatalog.from_dict(_load("store_products"))
	assert_eq(cat.products.size(), 3, "three store products")
	var super_upload = null
	for p in cat.products:
		if p.sku == "super_upload":
			super_upload = p
	assert_not_null(super_upload, "super_upload product present")
	assert_true(super_upload.is_entitlement(), "super_upload grants an entitlement, not tokens")
	assert_eq(super_upload.price_usd_cents, 1999)
	assert_eq(super_upload.price_display, "$19.99")
	# A token pack grants tokens, never an entitlement.
	var unlock_pack = null
	for p in cat.products:
		if p.sku == "unlock_token_10":
			unlock_pack = p
	assert_eq(unlock_pack.kind, "unlock")
	assert_eq(unlock_pack.token_amount, 10)
	assert_false(unlock_pack.is_entitlement())

func test_auth_mirror() -> void:
	var r := AuthDTO.AuthResult.from_dict(_load("auth"))
	assert_eq(r.user.username, "dev_player")
	assert_false(r.user.is_artist)
	assert_true(r.session.is_present(), "session has an access token")
	assert_eq(r.session.token_type, "bearer")
