# store_bridge_test.gd — the Godot STOREKIT BRIDGE seam (SPEC §10, §17, §23).
#
# Verifies the full LOCAL purchase loop WITHOUT Apple:
#   dev purchase -> a clearly-labelled sandbox StoreKitTransaction
#                -> to_validate_body() -> a MOCK api_client posts /iap/validate
#                -> server-shaped `granted` result.
# The mock verifier mirrors the real server's DevReceiptVerifier
# (services/api/src/modules/iap/verifier.ts): it base64url-decodes the
# `DEV-SANDBOX.` receipt and grants ONLY when the encoded ids match the request,
# refusing any fabricated receipt — so this proves the receipt round-trips and
# that the seam cannot fake a success (SPEC §10). Also checks the Apple adapter
# honestly reports itself unavailable (the reality gate) and that the factory
# never hands back a mock on iOS.
extends TestBase

# ---------------------------------------------------------------------------
# MockApiClient — stands in for ApiClient.validate_purchase. It mirrors the
# server's dev verifier + grant/dedupe path (NOT a real network / Apple call).
# ---------------------------------------------------------------------------
class MockApiClient:
	extends RefCounted
	var posted_bodies: Array = []
	var _seen_txns: Dictionary = {}  # transaction_id -> true (server-side dedupe)

	# Mirror of POST /iap/validate for a dev receipt. Returns an ApiResult whose
	# data is an IapValidateResponse-shaped dict.
	func validate_purchase(body: Dictionary) -> ApiResult:
		posted_bodies.append(body.duplicate(true))
		var product_id := str(body.get("product_id", ""))
		var txn_id := str(body.get("transaction_id", ""))
		var token := str(body.get("signed_transaction", ""))
		var payload = _parse_dev_receipt(token)
		var matches: bool = payload is Dictionary \
			and str(payload.get("product_id", "")) == product_id \
			and str(payload.get("transaction_id", "")) == txn_id
		if not matches:
			return ApiResult.success(200, {
				"valid": false, "result": StoreDTO.RESULT_INVALID,
				"product_id": product_id, "transaction_id": txn_id,
			})
		if _seen_txns.has(txn_id):
			# Already granted once — idempotent dedupe, no re-credit (SPEC §10).
			return ApiResult.success(200, {
				"valid": true, "result": StoreDTO.RESULT_DUPLICATE,
				"product_id": product_id, "transaction_id": txn_id,
			})
		_seen_txns[txn_id] = true
		return ApiResult.success(200, {
			"valid": true, "result": StoreDTO.RESULT_GRANTED,
			"product_id": product_id, "transaction_id": txn_id,
			"purchase_id": "purchase-%d" % _seen_txns.size(),
			"granted": {"kind": "unlock", "token_amount": 10},
			"wallet": {"unlock": {"total": 110, "free": 100, "purchased": 10}},
		})

	# PURE mirror of parseDevReceipt() on the server (base64url JSON after prefix).
	func _parse_dev_receipt(token: String):
		var prefix := StoreKitTransaction.DEV_RECEIPT_PREFIX
		if not token.begins_with(prefix):
			return null
		var json := StoreKitTransaction._b64url_decode(token.substr(prefix.length()))
		var parsed = JSON.parse_string(json)
		if not (parsed is Dictionary):
			return null
		return parsed

func _dev() -> StoreKitBridge.DevStoreKitBridge:
	return StoreKitBridge.DevStoreKitBridge.new()

# ---------------------------------------------------------------------------
# Factory + adapter availability (reality gate)
# ---------------------------------------------------------------------------
func test_factory_selects_dev_off_ios() -> void:
	# Tests never run on an iOS feature build, so the default is the dev adapter.
	var bridge := StoreKitBridge.create()
	assert_false(OS.has_feature("ios"), "test host is not an iOS build")
	assert_eq(bridge.provider_name(), "dev-sandbox", "default off-iOS is the dev adapter")
	assert_true(bridge.is_available(), "dev adapter is available locally")

func test_factory_force_apple_is_scaffold() -> void:
	var bridge := StoreKitBridge.create({"force": "apple"})
	assert_eq(bridge.provider_name(), "apple-storekit")
	assert_false(bridge.is_available(), "StoreKit unavailable until the iOS plugin is wired")

func test_factory_force_dev() -> void:
	var bridge := StoreKitBridge.create({"force": "dev"})
	assert_eq(bridge.provider_name(), "dev-sandbox")

func test_apple_adapter_never_fakes_success() -> void:
	# The real Apple adapter's list/purchase/restore are COROUTINES (real StoreKit
	# resolves async). With no native plugin present they resolve immediately to an
	# honest empty/failed result — never a fabricated success (SPEC §10).
	var apple := StoreKitBridge.AppleStoreKitBridge.new()
	assert_false(apple.is_available(), "unavailable, not a silent mock")
	var res: StoreKitBridge.PurchaseResult = await apple.purchase("song.money.alienbeing.tokens.unlock.10")
	assert_false(res.ok, "cannot start a real purchase in this build")
	assert_false(res.cancelled, "unavailable is an error, not a user cancel")
	assert_null(res.transaction, "no fabricated transaction")
	var products: Array = await apple.list_products()
	assert_eq(products.size(), 0, "no products without the storefront")
	var restored: Array = await apple.restore()
	assert_eq(restored.size(), 0, "nothing to restore without StoreKit")

func test_abstract_bridge_is_inert() -> void:
	var base := StoreKitBridge.new()
	assert_false(base.is_available())
	assert_false(base.purchase("x").ok)
	assert_eq(base.list_products().size(), 0)

# ---------------------------------------------------------------------------
# list_products
# ---------------------------------------------------------------------------
func test_dev_lists_all_products() -> void:
	var products := _dev().list_products()
	assert_eq(products.size(), 3, "three default products")
	var ids: Array = []
	for p in products:
		ids.append(p.apple_product_id)
	assert_true(ids.has("song.money.alienbeing.tokens.unlock.10"), "unlock pack present")
	assert_true(ids.has("song.money.alienbeing.entitlement.super_upload"), "super-upload present")

func test_dev_lists_products_by_id() -> void:
	var products := _dev().list_products(
		PackedStringArray(["song.money.alienbeing.entitlement.super_upload", "song.money.alienbeing.does_not_exist"]))
	assert_eq(products.size(), 1, "only the known id resolves")
	assert_eq(products[0].apple_product_id, "song.money.alienbeing.entitlement.super_upload")
	assert_false(products[0].is_consumable(), "super-upload is a non-consumable entitlement")

func test_dev_configure_products() -> void:
	var dev := _dev()
	dev.configure_products([
		StoreKitProduct.make("song.money.alienbeing.tokens.unlock.10", "10 Unlock Tokens", "$1.00"),
	])
	assert_eq(dev.list_products().size(), 1, "storefront replaced")

# ---------------------------------------------------------------------------
# purchase -> sandbox transaction
# ---------------------------------------------------------------------------
func test_dev_purchase_produces_sandbox_transaction() -> void:
	var res := _dev().purchase("song.money.alienbeing.tokens.unlock.10")
	assert_true(res.ok, "dev purchase returns a transaction")
	assert_false(res.cancelled)
	var txn := res.transaction
	assert_not_null(txn)
	assert_true(txn.is_sandbox, "clearly marked sandbox — never shown as real")
	assert_eq(txn.environment, StoreKitTransaction.ENV_SANDBOX)
	assert_eq(txn.product_id, "song.money.alienbeing.tokens.unlock.10")
	assert_ne(txn.transaction_id, "", "carries a transaction id for server dedupe")
	assert_true(txn.signed_transaction.begins_with("DEV-SANDBOX."),
		"receipt is clearly labelled DEV-SANDBOX")

func test_dev_purchase_unknown_product_fails() -> void:
	var res := _dev().purchase("song.money.alienbeing.nope")
	assert_false(res.ok, "unknown product → no transaction")
	assert_null(res.transaction)

func test_validate_body_shape() -> void:
	var res := _dev().purchase("song.money.alienbeing.tokens.upload.1")
	var body := res.transaction.to_validate_body()
	assert_eq(body["platform"], "apple", "Apple IAP only (SPEC §10)")
	assert_eq(body["product_id"], "song.money.alienbeing.tokens.upload.1")
	assert_eq(body["environment"], "sandbox")
	assert_true(body.has("signed_transaction"), "carries the receipt to verify server-side")

func test_sandbox_receipt_round_trips_like_the_server() -> void:
	# Prove the base64url receipt decodes exactly the way the server's
	# parseDevReceipt() does, carrying the same ids.
	var res := _dev().purchase("song.money.alienbeing.tokens.unlock.10")
	var token: String = res.transaction.signed_transaction
	var json := StoreKitTransaction._b64url_decode(token.substr("DEV-SANDBOX.".length()))
	var payload = JSON.parse_string(json)
	assert_true(payload is Dictionary, "receipt payload decodes")
	assert_eq(payload["product_id"], res.transaction.product_id)
	assert_eq(payload["transaction_id"], res.transaction.transaction_id)
	assert_true(str(payload.get("note", "")).contains("DEV-SANDBOX"), "self-labelled dev-only")

# ---------------------------------------------------------------------------
# THE ACCEPTANCE: dev purchase -> transaction -> mock /iap/validate -> granted
# ---------------------------------------------------------------------------
func test_dev_purchase_validates_through_mock_api() -> void:
	var dev := _dev()
	var api := MockApiClient.new()

	var res := dev.purchase("song.money.alienbeing.tokens.unlock.10")
	assert_true(res.ok, "sandbox purchase produced a transaction")

	# The CLIENT never decides the outcome — it hands the receipt to the server.
	var api_res := api.validate_purchase(res.transaction.to_validate_body())
	assert_true(api_res.ok, "server (mock) accepted the request")
	assert_eq(api.posted_bodies.size(), 1, "exactly one /iap/validate post")

	var vr := StoreDTO.ValidateResult.from_dict(api_res.data)
	assert_true(vr.valid, "server verified the sandbox receipt")
	assert_eq(vr.result, StoreDTO.RESULT_GRANTED, "granted — the SERVER said so")
	assert_eq(vr.transaction_id, res.transaction.transaction_id, "echoes the dedupe id")
	assert_true(vr.has_grant and vr.granted.token_amount == 10, "credited 10 unlock tokens")

func test_mock_api_rejects_fabricated_receipt() -> void:
	# A hand-rolled "success" that is NOT a real server-issued grant must be
	# refused — the seam cannot fake a purchase (SPEC §10).
	var api := MockApiClient.new()
	var body := {
		"platform": "apple",
		"product_id": "song.money.alienbeing.tokens.unlock.10",
		"transaction_id": "forged-123",
		"signed_transaction": "totally-not-a-real-receipt",
		"environment": "sandbox",
	}
	var api_res := api.validate_purchase(body)
	var vr := StoreDTO.ValidateResult.from_dict(api_res.data)
	assert_false(vr.valid, "fabricated receipt is rejected")
	assert_eq(vr.result, StoreDTO.RESULT_INVALID)

func test_mock_api_dedupes_replayed_transaction() -> void:
	# Replaying the SAME transaction never re-credits (idempotent, SPEC §10).
	var dev := _dev()
	var api := MockApiClient.new()
	var txn := dev.purchase("song.money.alienbeing.tokens.unlock.10").transaction
	var first := StoreDTO.ValidateResult.from_dict(api.validate_purchase(txn.to_validate_body()).data)
	var second := StoreDTO.ValidateResult.from_dict(api.validate_purchase(txn.to_validate_body()).data)
	assert_eq(first.result, StoreDTO.RESULT_GRANTED, "first grant")
	assert_eq(second.result, StoreDTO.RESULT_DUPLICATE, "replay is a dedupe, not a new grant")

# ---------------------------------------------------------------------------
# restore (non-consumables only)
# ---------------------------------------------------------------------------
func test_restore_replays_non_consumable() -> void:
	var dev := _dev()
	# Buy the durable super-upload entitlement, then restore it.
	var bought := dev.purchase("song.money.alienbeing.entitlement.super_upload")
	assert_true(bought.ok)
	var restored := dev.restore()
	assert_eq(restored.size(), 1, "the non-consumable is restorable")
	var txn: StoreKitTransaction = restored[0]
	assert_true(txn.restored, "marked as a restore")
	assert_eq(txn.product_id, "song.money.alienbeing.entitlement.super_upload")
	assert_eq(txn.original_transaction_id, bought.transaction.original_transaction_id,
		"restore ties back to the original purchase")

func test_restore_ignores_consumables() -> void:
	var dev := _dev()
	# Buying token packs (consumables) leaves nothing to restore.
	dev.purchase("song.money.alienbeing.tokens.unlock.10")
	dev.purchase("song.money.alienbeing.tokens.upload.1")
	assert_eq(dev.restore().size(), 0, "consumables are never restored (already credited)")

func test_restored_transaction_validates_through_mock_api() -> void:
	var dev := _dev()
	var api := MockApiClient.new()
	dev.purchase("song.money.alienbeing.entitlement.super_upload")
	var restored := dev.restore()
	var api_res := api.validate_purchase(restored[0].to_validate_body())
	var vr := StoreDTO.ValidateResult.from_dict(api_res.data)
	assert_true(vr.valid, "restored receipt re-verifies server-side")
