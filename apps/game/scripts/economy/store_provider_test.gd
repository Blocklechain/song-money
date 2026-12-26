# store_provider_test.gd — the Godot IAP seam (SPEC §23). Verifies the DEV/sandbox
# adapter builds a correctly-shaped, clearly-labelled DEV-SANDBOX verification
# request (never a fabricated grant), and that the production StoreKit provider
# reports itself UNAVAILABLE rather than silently mocking a purchase.
extends TestBase

func _product() -> StoreDTO.Product:
	return StoreDTO.Product.from_dict({
		"sku": "unlock_token_10",
		"apple_product_id": "song.money.alienbeing.tokens.unlock.10",
		"kind": "unlock",
		"token_amount": 10,
		"price_usd_cents": 100,
		"price_display": "$1.00",
		"title": "10 Unlock Tokens",
		"description": "",
		"active": true,
	})

func test_dev_provider_available_and_labelled() -> void:
	var dev := StoreProvider.DevStoreProvider.new()
	assert_true(dev.is_available(), "dev adapter is available for local testing")
	assert_eq(dev.provider_name(), "dev-sandbox", "clearly labelled as dev-sandbox")

func test_dev_provider_builds_sandbox_receipt() -> void:
	var dev := StoreProvider.DevStoreProvider.new()
	var intent := dev.begin_purchase(_product())
	assert_true(intent.ok, "intent produced")
	var body := intent.request_body
	assert_eq(body["platform"], "apple", "Apple IAP only (SPEC §10)")
	assert_eq(body["product_id"], "song.money.alienbeing.tokens.unlock.10")
	assert_eq(body["environment"], "sandbox")
	var receipt := str(body["signed_transaction"])
	assert_true(receipt.begins_with("DEV-SANDBOX."), "receipt is clearly labelled DEV-SANDBOX")
	# The payload decodes and is marked as dev-only (not a real Apple grant).
	var decoded = JSON.parse_string(Marshalls.base64_to_utf8(receipt.substr("DEV-SANDBOX.".length())))
	assert_true(decoded is Dictionary, "receipt payload decodes")
	assert_true(str(decoded.get("note", "")).contains("DEV-SANDBOX"), "payload is self-labelled dev-only")

func test_dev_provider_rejects_bad_product() -> void:
	var dev := StoreProvider.DevStoreProvider.new()
	var intent := dev.begin_purchase(null)
	assert_false(intent.ok, "no product → no intent")

func test_apple_provider_unavailable_stub() -> void:
	var apple := StoreProvider.AppleStoreProvider.new()
	assert_false(apple.is_available(), "StoreKit not wired → unavailable, never a silent mock")
	var intent := apple.begin_purchase(_product())
	assert_false(intent.ok, "cannot start a real purchase in this build")
	assert_false(intent.cancelled, "unavailable is an error, not a user cancel")

func test_base_provider_is_abstract() -> void:
	var base := StoreProvider.new()
	assert_false(base.is_available())
	assert_false(base.begin_purchase(_product()).ok)
