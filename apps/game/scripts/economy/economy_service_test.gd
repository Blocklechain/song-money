# economy_service_test.gd — the Phase-3 economy acceptance, met with FREE-GRANT
# tokens and no real purchase (SPEC §10, §23). Drives the `Economy` service in
# OFFLINE/FIXTURE mode: sign in → wallet shows the 100 free unlock tokens → unlock
# a song (one token spent) → replay is idempotent (no recharge) → a second song
# spends another. Also checks the IAP purchase path refuses to fabricate a grant.
extends TestBase

const SONG_A := "11111111-1111-4111-8111-111111111111"
const SONG_B := "33333333-3333-4333-8333-333333333333"

func before_each() -> void:
	Api.set_offline(true)
	Api.offline_backend().reset()
	Api._clear_session()
	# Reset the service's presentational caches.
	Economy._wallet = null
	Economy._store = null
	Economy._unlocked.clear()

func after_each() -> void:
	Api._clear_session()
	Api.set_offline(false)

func test_provider_selected() -> void:
	assert_not_null(Economy.provider(), "an IAP provider is wired")

func test_free_grant_wallet() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	var w = await Economy.refresh_wallet()
	assert_not_null(w, "wallet loaded")
	assert_eq(w.unlock.total, 100, "100 free unlock tokens (signup grant)")
	assert_eq(w.unlock.free_balance, 100)
	assert_eq(w.unlock.purchased_balance, 0, "free and purchased tracked separately")

func test_unlock_spends_one_free_token() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	await Economy.refresh_wallet()
	var r = await Economy.unlock(SONG_A)
	assert_not_null(r, "unlock succeeded")
	assert_true(r.unlocked)
	assert_false(r.already_unlocked, "fresh unlock")
	assert_eq(r.source, "token", "spent an unlock token")
	assert_eq(r.unlock_balance.total, 99, "balance down by one")
	assert_true(Economy.is_unlocked(SONG_A), "service caches the unlock")
	assert_eq(Economy.cached_wallet().unlock.total, 99, "cached wallet folded the new balance")

func test_unlock_is_idempotent_no_recharge() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	await Economy.refresh_wallet()
	await Economy.unlock(SONG_A)
	var again = await Economy.unlock(SONG_A)
	assert_true(again.already_unlocked, "replay is idempotent")
	assert_eq(again.unlock_balance.total, 99, "replay does NOT spend another token")
	# A fresh wallet read confirms the spend persisted and only one was spent.
	var w = await Economy.refresh_wallet()
	assert_eq(w.unlock.total, 99, "still 99 after the idempotent replay")

func test_second_song_spends_another() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	await Economy.refresh_wallet()
	await Economy.unlock(SONG_A)
	var r = await Economy.unlock(SONG_B)
	assert_false(r.already_unlocked)
	assert_eq(r.unlock_balance.total, 98, "two unique unlocks → two tokens spent")

func test_unlock_emits_signal() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	await Economy.refresh_wallet()
	var seen := {"song": "", "unlocked": false}
	var cb := func(song_id, unlocked):
		seen["song"] = song_id
		seen["unlocked"] = unlocked
	Economy.unlock_changed.connect(cb)
	await Economy.unlock(SONG_A)
	Economy.unlock_changed.disconnect(cb)
	assert_eq(seen["song"], SONG_A, "unlock_changed carried the song id")
	assert_true(seen["unlocked"])

func test_store_loads() -> void:
	var cat = await Economy.load_store()
	assert_not_null(cat, "store catalog loads offline")
	assert_eq(cat.products.size(), 3)

func test_purchase_never_fabricated_offline() -> void:
	# The DEV provider can build a receipt, but offline verification is refused,
	# so purchase() returns null — never a fake "granted" (SPEC §10).
	await Api.sign_in("dev_player", "pw_123456")
	Economy.set_provider(StoreProvider.DevStoreProvider.new())
	var product := StoreDTO.Product.from_dict({
		"sku": "unlock_token_10", "apple_product_id": "song.money.alienbeing.tokens.unlock.10",
		"kind": "unlock", "token_amount": 10, "price_usd_cents": 100, "price_display": "$1.00",
		"title": "10 Unlock Tokens", "description": "", "active": true,
	})
	var result = await Economy.purchase(product)
	assert_null(result, "no server-verified grant offline → no result, no fake success")

func test_purchase_unavailable_provider() -> void:
	Economy.set_provider(StoreProvider.AppleStoreProvider.new())
	var product := StoreDTO.Product.from_dict({"sku": "x", "apple_product_id": "y", "active": true})
	var result = await Economy.purchase(product)
	assert_null(result, "unavailable provider cannot purchase")
