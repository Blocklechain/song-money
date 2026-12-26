# economy_ui_test.gd — headless smoke tests for the Phase-3 WALLET + STORE +
# UNLOCK-CONFIRM UI (SPEC §10, §23).
#
# Everything runs in OFFLINE/FIXTURE mode against the free-grant economy (100
# unlock tokens on signup) — no real purchase is required or faked (SPEC §10).
# The screens are driven OFF-TREE: `_ready` only fires in the live tree, so each
# test instantiates a scene and calls its public method directly (the screens
# build their UI in those methods, not only in `_ready`). Assertions confirm the
# UI reflects the SERVER-AUTHORITATIVE wallet — never a client-computed balance.
extends TestBase

const SONG_A := "11111111-1111-4111-8111-111111111111"
const SONG_B := "22222222-2222-4222-8222-222222222222"

const WALLET_SCENE := "res://scenes/economy/wallet.tscn"
const STORE_SCENE := "res://scenes/economy/store.tscn"
const UNLOCK_SCENE := "res://scenes/economy/unlock_confirm.tscn"

func before_each() -> void:
	Api.set_offline(true)
	Api.offline_backend().reset()
	Api._clear_session()
	Economy._wallet = null
	Economy._store = null
	Economy._unlocked.clear()

func after_each() -> void:
	Api._clear_session()
	Api.set_offline(false)

# --- WALLET ----------------------------------------------------------------

func test_wallet_binds_fixture_balance() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	var wallet = load(WALLET_SCENE).instantiate()
	await wallet.refresh()
	# Two balance pills built (unlock + upload), reflecting the server wallet.
	var pills = wallet._pills.get_children()
	assert_eq(pills.size(), 2, "wallet shows one pill per token kind")
	var unlock_pill = pills[0]
	assert_eq(unlock_pill._total.text, "100", "unlock pill shows the 100 free-grant tokens from the server")
	assert_true(unlock_pill._split.text.contains("100 free"), "free vs purchased shown separately (SPEC §10)")
	assert_false(wallet._status.visible, "no 'sign in' prompt when authenticated")
	wallet.free()

func test_wallet_prompts_when_signed_out() -> void:
	# No sign-in → GET /wallet is unauthorized → the screen must not invent a balance.
	var wallet = load(WALLET_SCENE).instantiate()
	await wallet.refresh()
	assert_eq(wallet._pills.get_child_count(), 0, "no balance pills without a server wallet")
	assert_true(wallet._status.visible, "signed-out prompt shown instead of a fake balance")
	wallet.free()

# --- STORE -----------------------------------------------------------------

func test_store_lists_products() -> void:
	var store = load(STORE_SCENE).instantiate()
	await store.load_products()
	var buttons = store._list.get_children()
	assert_eq(buttons.size(), 3, "store lists all three active products")
	var skus: Array = []
	for b in buttons:
		skus.append(b._sku)
	assert_true(skus.has("unlock_token_10"), "unlock token pack listed")
	assert_true(skus.has("super_upload"), "super-upload entitlement listed")
	store.free()

func test_store_shows_server_balance() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	var store = load(STORE_SCENE).instantiate()
	await store.load_products()
	await store.refresh_balance()
	assert_true(store._balance_pill.visible, "store reflects the server wallet balance")
	assert_eq(store._balance_pill._total.text, "100", "server-authoritative balance shown, not computed")
	store.free()

func test_store_buy_disabled_offline_never_fakes_grant() -> void:
	# The dev provider is available, but offline verification is refused, so a buy
	# can never resolve to a fabricated grant (SPEC §10).
	await Api.sign_in("dev_player", "pw_123456")
	Economy.set_provider(StoreProvider.DevStoreProvider.new())
	var store = load(STORE_SCENE).instantiate()
	await store.load_products()
	var product := StoreDTO.Product.from_dict({
		"sku": "unlock_token_10", "apple_product_id": "song.money.alienbeing.tokens.unlock.10",
		"kind": "unlock", "token_amount": 10, "price_usd_cents": 100, "price_display": "$1.00",
		"title": "10 Unlock Tokens", "description": "", "active": true,
	})
	await store._on_buy("unlock_token_10", product)
	# No server-verified grant offline → balance unchanged (still the 100 free grant).
	await store.refresh_balance()
	assert_eq(store._balance_pill._total.text, "100", "offline buy did not fabricate a grant")
	store.free()

# --- UNLOCK CONFIRM --------------------------------------------------------

func test_unlock_confirm_reflects_server_balance() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	var dlg = load(UNLOCK_SCENE).instantiate()
	await dlg.open({"song_id": SONG_A, "title": "Neon Pulse"})
	assert_true(dlg.visible, "dialog opens")
	assert_not_null(dlg._balance, "dialog read the server wallet")
	assert_eq(dlg._balance.total, 100, "dialog reflects the server balance, not a client guess")
	assert_true(dlg.can_confirm(), "can unlock with tokens available")
	assert_true(dlg._balance_label.text.contains("100"), "balance shown to the player")
	dlg.free()

func test_unlock_confirm_spends_token_and_routes_into_play() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	var dlg = load(UNLOCK_SCENE).instantiate()
	var seen := {"song": "", "source": "", "hit": false}
	dlg.unlocked.connect(func(song_id, source):
		seen["song"] = song_id
		seen["source"] = source
		seen["hit"] = true)
	await dlg.open({"song_id": SONG_A, "title": "Neon Pulse", "play_difficulty": "medium"})

	var prior_state: int = GameFlow.state
	var prior_diff: String = GameFlow.pending_difficulty
	await dlg.confirm()

	assert_true(seen["hit"], "unlocked signal fired after the server confirmed")
	assert_eq(seen["song"], SONG_A, "signal carried the song id")
	assert_eq(seen["source"], "token", "a token was spent (not a free campaign)")
	# The spend went through Economy.unlock → Api.unlock_song → the backend:
	# the offline backend only records an unlock via that one api_client method.
	assert_true(Api.offline_backend().is_unlocked(SONG_A), "unlock recorded server-side (Api.unlock_song path)")
	assert_eq(Api.offline_backend().unlock_token_balance(), 99, "exactly one unlock token spent")
	# ...and it routed into play exactly like the song-select handoff.
	assert_eq(GameFlow.pending_difficulty, "medium", "difficulty handed to gameplay")
	assert_eq(GameFlow.state, GameFlow.State.PLAYING, "routed into PLAYING on success")
	assert_false(dlg.visible, "dialog dismissed after routing")

	# Restore live GameFlow so later suites see a clean state.
	GameFlow.pending_difficulty = prior_diff
	GameFlow.to_state(prior_state)
	dlg.free()

func test_unlock_confirm_cancel_spends_nothing() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	var dlg = load(UNLOCK_SCENE).instantiate()
	var cancelled := {"hit": false}
	var unlocked := {"hit": false}
	dlg.cancelled.connect(func(): cancelled["hit"] = true)
	dlg.unlocked.connect(func(_s, _src): unlocked["hit"] = true)
	await dlg.open({"song_id": SONG_A, "title": "Neon Pulse"})
	dlg.cancel()
	assert_true(cancelled["hit"], "cancel emitted")
	assert_false(unlocked["hit"], "cancel did not unlock")
	assert_false(Api.offline_backend().is_unlocked(SONG_A), "no song unlocked")
	assert_eq(Api.offline_backend().unlock_token_balance(), 100, "no token spent on cancel")
	assert_false(dlg.visible, "dialog dismissed on cancel")
	dlg.free()

func test_unlock_confirm_idempotent_replay_no_recharge() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	# First unlock through the service.
	await Economy.refresh_wallet()
	await Economy.unlock(SONG_A)
	assert_eq(Api.offline_backend().unlock_token_balance(), 99, "first unlock spent one")
	# Confirming again on the already-owned song must succeed WITHOUT recharging.
	var dlg = load(UNLOCK_SCENE).instantiate()
	var seen := {"hit": false}
	dlg.unlocked.connect(func(_s, _src): seen["hit"] = true)
	await dlg.open({"song_id": SONG_A, "title": "Neon Pulse"})
	await dlg.confirm()
	assert_true(seen["hit"], "idempotent replay still reports unlocked")
	assert_eq(Api.offline_backend().unlock_token_balance(), 99, "replay did NOT spend another token (SPEC §10)")
	dlg.free()

func test_unlock_confirm_free_campaign_no_token() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	var dlg = load(UNLOCK_SCENE).instantiate()
	await dlg.open({"song_id": SONG_B, "title": "Free Track", "free_to_unlock": true})
	assert_true(dlg.can_confirm(), "a free-unlock is always confirmable")
	assert_true(dlg._cost_label.text.to_lower().contains("free"), "free unlock labelled, no token cost")
	assert_false(dlg._store_btn.visible, "no 'get tokens' prompt for a free unlock")
	dlg.free()
