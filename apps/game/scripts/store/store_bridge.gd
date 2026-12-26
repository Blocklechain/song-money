# StoreKitBridge — the Godot STOREKIT BRIDGE SEAM (SPEC §10, §17).
#
# One interface, two adapters, selected by platform/flag — so the rest of the
# client (and the economy service) can drive IAP without knowing whether a real
# StoreKit purchase or a local dev simulation is behind it:
#
#   list_products(ids) -> Array[StoreKitProduct]   query the storefront
#   purchase(product_id) -> PurchaseResult         buy one product -> a transaction
#   restore() -> Array[StoreKitTransaction]        restore prior non-consumables
#
# The bridge only ever OBTAINS a receipt (a StoreKitTransaction). It NEVER decides
# whether a purchase succeeded and NEVER credits anything — the only trusted
# outcome is what the server's ReceiptVerifier returns from POST /iap/validate
# (SPEC §10: never trust a client balance or success flag). The caller takes the
# transaction's `to_validate_body()` and submits it through `ApiClient`.
#
# Adapters:
#   * DevStoreKitBridge   — a CLEARLY-LABELLED local dev/sandbox adapter. It
#     simulates a storefront and yields `DEV-SANDBOX.*` sandbox transactions that
#     the dev server's verifier accepts. It cannot produce a real Apple grant; it
#     exists so the full purchase -> /iap/validate -> wallet loop runs locally
#     without Apple (the reality gate), meeting the Phase-3 acceptance with FREE
#     grants / dev receipts rather than real money.
#   * AppleStoreKitBridge — the PRODUCTION StoreKit path. SCAFFOLD only:
#     `is_available()` is false until the iOS StoreKit plugin is wired (needs an
#     Apple Developer account, App Store Connect products, and a device). It never
#     fabricates an Apple success — see README.md for the plugin + export steps.
#
# This file intentionally carries `class_name StoreKitBridge` and does NOT reuse
# the economy module's `StoreProvider` global (a distinct, narrower seam). The two
# can coexist; the bridge is the fuller list/purchase/restore storefront.
class_name StoreKitBridge
extends RefCounted

# The outcome of asking the bridge to buy a product. On `ok`, `transaction`
# carries the receipt to verify server-side. `cancelled` distinguishes a user
# cancel (UI stays quiet) from an error. `ok` here means "StoreKit returned a
# transaction", NOT "the purchase is granted" — only the server grants (SPEC §10).
class PurchaseResult:
	var ok: bool = false
	var cancelled: bool = false
	var transaction: StoreKitTransaction = null
	var error: String = ""

	static func success(txn: StoreKitTransaction) -> PurchaseResult:
		var r := PurchaseResult.new()
		r.ok = true
		r.transaction = txn
		return r

	static func fail(message: String) -> PurchaseResult:
		var r := PurchaseResult.new()
		r.error = message
		return r

	static func user_cancelled() -> PurchaseResult:
		var r := PurchaseResult.new()
		r.cancelled = true
		r.error = "cancelled"
		return r

# Short label for logs / UI, so a dev/sandbox purchase is never shown as real.
func provider_name() -> String:
	return "abstract"

# Whether purchases can actually be made through this bridge right now.
func is_available() -> bool:
	return false

# Query the storefront for products (StoreKit looks products up by id). Pass the
# Apple product ids from the server catalog; an empty array means "all known".
# Returns Array[StoreKitProduct]. Coroutine: real StoreKit resolves async; the
# dev adapter resolves synchronously so headless tests are deterministic.
func list_products(_apple_product_ids: PackedStringArray = PackedStringArray()) -> Array:
	return []

# Begin a purchase for `apple_product_id`. Returns a PurchaseResult. Coroutine.
func purchase(_apple_product_id: String) -> PurchaseResult:
	return PurchaseResult.fail("StoreKitBridge is abstract")

# Restore previously-purchased NON-CONSUMABLES (durable entitlements such as
# super-upload). Returns Array[StoreKitTransaction] to re-verify server-side.
# Consumables (token packs) are never restored — the server already credited them.
func restore() -> Array:
	return []

# ---------------------------------------------------------------------------
# Factory — pick the adapter by platform / flag. Real StoreKit on iOS (scaffold
# until the plugin is present), the clearly-labelled dev adapter everywhere else.
# `opts.force` ("dev" | "apple") overrides detection for tests / explicit wiring.
# NEVER returns a mock on a production iOS build without the plugin: there it
# returns the Apple adapter, which honestly reports is_available() == false.
# ---------------------------------------------------------------------------
static func create(opts: Dictionary = {}) -> StoreKitBridge:
	var forced := str(opts.get("force", ""))
	if forced == "apple":
		return AppleStoreKitBridge.new()
	if forced == "dev":
		return DevStoreKitBridge.new()
	if OS.has_feature("ios"):
		return AppleStoreKitBridge.new()
	return DevStoreKitBridge.new()


# ---------------------------------------------------------------------------
# DevStoreKitBridge — LOCAL DEV / SANDBOX ONLY. Not a real purchase path.
# ---------------------------------------------------------------------------
class DevStoreKitBridge:
	extends StoreKitBridge

	# Simulated storefront mirroring the default Apple product ids (the server
	# catalog, GET /iap/products, stays authoritative for grants). Override with
	# configure_products() to match a specific server catalog in a test.
	var _products: Array = []  # Array[StoreKitProduct]
	# Non-consumables this session has "bought", so restore() can replay them.
	var _owned_non_consumables: Dictionary = {}  # apple_product_id -> original_transaction_id
	var _counter: int = 0

	func _init() -> void:
		_products = _default_products()

	func _default_products() -> Array:
		return [
			StoreKitProduct.make("song.money.alienbeing.tokens.upload.1", "1 Upload Token",
				"$1.00", StoreKitProduct.TYPE_CONSUMABLE, 100, "Publish one more song."),
			StoreKitProduct.make("song.money.alienbeing.tokens.unlock.10", "10 Unlock Tokens",
				"$1.00", StoreKitProduct.TYPE_CONSUMABLE, 100, "Permanently unlock 10 songs."),
			StoreKitProduct.make("song.money.alienbeing.entitlement.super_upload", "Super Upload",
				"$19.99", StoreKitProduct.TYPE_NON_CONSUMABLE, 1999,
				"One-time bulk-publish your whole catalog."),
		]

	# Replace the simulated storefront (e.g. built from the server catalog in a test).
	func configure_products(products: Array) -> void:
		_products = products.duplicate()

	func provider_name() -> String:
		return "dev-sandbox"

	func is_available() -> bool:
		# Available for local testing against a dev server; the dev verifier is
		# what actually grants. Never compiled into a production store build.
		return true

	func _find(apple_product_id: String) -> StoreKitProduct:
		for p in _products:
			if p is StoreKitProduct and p.apple_product_id == apple_product_id:
				return p
		return null

	func list_products(apple_product_ids: PackedStringArray = PackedStringArray()) -> Array:
		if apple_product_ids.is_empty():
			return _products.duplicate()
		var out: Array = []
		for id in apple_product_ids:
			var p := _find(id)
			if p != null:
				out.append(p)
		return out

	func _next_txn_id(prefix: String, apple_product_id: String) -> String:
		_counter += 1
		# Deterministic-enough, unique per call; the server dedupes by this id.
		return "%s-%s-%d-%d" % [prefix, apple_product_id.get_slice(".", apple_product_id.get_slice_count(".") - 1), Time.get_ticks_msec(), _counter]

	func purchase(apple_product_id: String) -> PurchaseResult:
		var product := _find(apple_product_id)
		if product == null:
			return PurchaseResult.fail("unknown product: %s" % apple_product_id)
		var txn_id := _next_txn_id("dev", apple_product_id)
		var original := ""
		if not product.is_consumable():
			# Non-consumables carry a stable original transaction id for restore.
			original = _owned_non_consumables.get(apple_product_id, txn_id)
			_owned_non_consumables[apple_product_id] = original
		var txn := StoreKitTransaction.new_dev_sandbox(apple_product_id, txn_id, original, false)
		return PurchaseResult.success(txn)

	func restore() -> Array:
		var out: Array = []
		for apple_product_id in _owned_non_consumables.keys():
			var original: String = _owned_non_consumables[apple_product_id]
			# A fresh re-verifiable transaction id, tied to the original purchase.
			var txn_id := _next_txn_id("restore", apple_product_id)
			out.append(StoreKitTransaction.new_dev_sandbox(apple_product_id, txn_id, original, true))
		return out


# ---------------------------------------------------------------------------
# AppleStoreKitBridge — the PRODUCTION StoreKit path (SPEC §10, §17).
#
# This is the REAL adapter, present and selected on device. It drives the native
# iOS StoreKit 2 plugin that registers an Engine singleton named by
# PLUGIN_SINGLETON ("SongMoneyStoreKit") — see README.md "Wiring real StoreKit".
# Until that plugin is present (local dev, a desktop build, or an iOS build whose
# plugin is not wired), `_plugin()` is null, `is_available()` is false, and every
# call returns an HONEST empty/failed result — NEVER a fabricated success or a
# silent mock (SPEC §10, reality gate). The dev/sandbox simulation lives in the
# clearly-labelled DevStoreKitBridge, never here.
#
# NATIVE PLUGIN CONTRACT (single-Dictionary signal payloads so `await` resolves
# to one value). The plugin calls into StoreKit 2 and emits a terminal result:
#
#   method  request_products(ids: PackedStringArray)
#   signal  products_result(result: Dictionary)
#             { "ok": bool, "error": String,
#               "products": [ { "product_id","display_name","description",
#                               "display_price","type"("consumable"|"non_consumable"),
#                               "price_cents":int } ] }
#   method  purchase(product_id: String)
#   signal  purchase_result(result: Dictionary)
#             { "status": "success"|"cancelled"|"pending"|"failed",
#               "error": String,
#               "transaction": { "product_id","transaction_id",
#                                "original_transaction_id","jws"(StoreKit 2 JWS),
#                                "environment": "Production"|"Sandbox" } }
#   method  restore()                      # wraps AppStore.sync()
#   signal  restore_result(result: Dictionary)
#             { "ok": bool, "error": String, "transactions": [ <transaction>, ... ] }
#
# The plugin MUST always emit a terminal result so each `await` below resolves;
# `status:"success"` MUST carry a StoreKit transaction with a real JWS.
# ---------------------------------------------------------------------------
class AppleStoreKitBridge:
	extends StoreKitBridge

	# The Engine singleton name the iOS StoreKit plugin registers once wired.
	# Until then it is absent and is_available() stays false.
	const PLUGIN_SINGLETON := "SongMoneyStoreKit"

	func provider_name() -> String:
		return "apple-storekit"

	func _plugin():
		if Engine.has_singleton(PLUGIN_SINGLETON):
			return Engine.get_singleton(PLUGIN_SINGLETON)
		return null

	func is_available() -> bool:
		# Real StoreKit is wired only when the iOS plugin singleton is present
		# (needs App Store Connect products + a device). Report unavailable rather
		# than silently substituting a mock (SPEC §10, reality gate).
		return _plugin() != null

	# Query the storefront. Coroutine: resolves when the plugin emits
	# products_result. Returns Array[StoreKitProduct]; [] when unavailable.
	func list_products(apple_product_ids: PackedStringArray = PackedStringArray()) -> Array:
		var plugin = _plugin()
		if plugin == null:
			return []
		plugin.request_products(apple_product_ids)
		var result: Dictionary = await plugin.products_result
		if not bool(result.get("ok", false)):
			push_warning("[StoreKit] request_products failed: %s" % str(result.get("error", "")))
			return []
		var out: Array = []
		for pd in result.get("products", []):
			if pd is Dictionary:
				out.append(_map_product(pd))
		return out

	# Begin a real purchase. Coroutine: resolves when the plugin emits
	# purchase_result. Returns a transaction ONLY on StoreKit `.success` with a
	# JWS — a cancel is user_cancelled(), anything else is an error (SPEC §10).
	func purchase(apple_product_id: String) -> PurchaseResult:
		var plugin = _plugin()
		if plugin == null:
			# Unavailable is an ERROR, never a silent mock / fake success (SPEC §10).
			return PurchaseResult.fail(
				"StoreKit is not available in this build (wire the iOS StoreKit plugin '%s' — see scripts/store/README.md)."
				% PLUGIN_SINGLETON)
		plugin.purchase(apple_product_id)
		var result: Dictionary = await plugin.purchase_result
		var status := str(result.get("status", "failed"))
		if status == "cancelled":
			return PurchaseResult.user_cancelled()
		if status != "success":
			# "pending" (Ask-to-Buy / SCA) and "failed" are NOT grants — the
			# server never sees a receipt, so nothing can be credited (SPEC §10).
			return PurchaseResult.fail(str(result.get("error", status)))
		var txn_dict = result.get("transaction", null)
		if not (txn_dict is Dictionary) or str(txn_dict.get("jws", "")) == "":
			# success WITHOUT a verifiable StoreKit transaction is refused — the
			# client must never assert a grant the server can't verify (SPEC §10).
			return PurchaseResult.fail("StoreKit reported success without a signed transaction")
		return PurchaseResult.success(_map_transaction(txn_dict, false))

	# Restore durable (non-consumable) entitlements. Coroutine: resolves when the
	# plugin emits restore_result. Returns Array[StoreKitTransaction] to re-verify.
	func restore() -> Array:
		var plugin = _plugin()
		if plugin == null:
			return []
		plugin.restore()
		var result: Dictionary = await plugin.restore_result
		if not bool(result.get("ok", false)):
			push_warning("[StoreKit] restore failed: %s" % str(result.get("error", "")))
			return []
		var out: Array = []
		for td in result.get("transactions", []):
			if td is Dictionary and str(td.get("jws", "")) != "":
				out.append(_map_transaction(td, true))
		return out

	# --- Mappers: native StoreKit payload -> the client value types -----------
	func _map_product(pd: Dictionary) -> StoreKitProduct:
		var type_str := str(pd.get("type", StoreKitProduct.TYPE_CONSUMABLE))
		var type := StoreKitProduct.TYPE_NON_CONSUMABLE if type_str == StoreKitProduct.TYPE_NON_CONSUMABLE else StoreKitProduct.TYPE_CONSUMABLE
		return StoreKitProduct.make(
			str(pd.get("product_id", "")),
			str(pd.get("display_name", "")),
			str(pd.get("display_price", "")),      # localized, storefront-formatted
			type,
			int(pd.get("price_cents", 0)),          # informational only; server is authoritative
			str(pd.get("description", "")))

	func _map_transaction(td: Dictionary, restored: bool) -> StoreKitTransaction:
		var t := StoreKitTransaction.new()
		t.product_id = str(td.get("product_id", ""))
		t.transaction_id = str(td.get("transaction_id", ""))
		t.original_transaction_id = str(td.get("original_transaction_id", ""))
		t.signed_transaction = str(td.get("jws", ""))   # StoreKit 2 JWS → server verifier
		var env := str(td.get("environment", "Production")).to_lower()
		var is_sandbox := env.begins_with("sandbox")
		t.environment = StoreKitTransaction.ENV_SANDBOX if is_sandbox else StoreKitTransaction.ENV_PRODUCTION
		t.is_sandbox = is_sandbox
		t.restored = restored
		return t
