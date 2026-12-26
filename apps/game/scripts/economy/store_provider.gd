# StoreProvider — the Godot-side IAP seam (SPEC §10).
#
# A StoreProvider turns a product the player chose into a VERIFICATION REQUEST
# BODY (IapValidateRequest) that `ApiClient.validate_purchase` sends to the
# server for SERVER-SIDE receipt verification. The provider NEVER decides whether
# a purchase succeeded — it only obtains a receipt; the server's verifier (its
# ReceiptVerifier seam) is authoritative (SPEC §10: never trust a client success
# flag).
#
# Two concrete providers:
#   * DevStoreProvider   — a CLEARLY-LABELLED local dev/sandbox adapter. It builds
#     a `DEV-SANDBOX.<base64url>` receipt (docs/API.md) the DEV server's verifier
#     accepts. It does NOT, and cannot, produce a real Apple grant — it only
#     exists so the purchase flow is exercisable locally against a dev server.
#   * AppleStoreProvider — the production StoreKit path. STUB: not implemented
#     here (real StoreKit needs an iOS plugin + App Store Connect + a device —
#     the reality gate). `is_available()` is false, so the store UI never pretends
#     a real purchase is possible when it is not.
class_name StoreProvider
extends RefCounted

# The outcome of asking the provider to start a purchase. On `ok`, hand
# `request_body` to ApiClient.validate_purchase. `cancelled` distinguishes a
# user cancel from an error (so the UI stays quiet on cancel).
class PurchaseIntent:
	var ok: bool = false
	var cancelled: bool = false
	var request_body: Dictionary = {}
	var error: String = ""

	static func success(body: Dictionary) -> PurchaseIntent:
		var p := PurchaseIntent.new()
		p.ok = true
		p.request_body = body
		return p

	static func fail(message: String) -> PurchaseIntent:
		var p := PurchaseIntent.new()
		p.error = message
		return p

	static func user_cancelled() -> PurchaseIntent:
		var p := PurchaseIntent.new()
		p.cancelled = true
		p.error = "cancelled"
		return p

# Short label for logs / UI (so a fixture/dev purchase is never mistaken for real).
func provider_name() -> String:
	return "abstract"

# Whether purchases can actually be made through this provider right now.
func is_available() -> bool:
	return false

# Begin a purchase for `product` (a StoreDTO.Product). Returns a PurchaseIntent.
func begin_purchase(_product) -> PurchaseIntent:
	return PurchaseIntent.fail("StoreProvider is abstract")


# ---------------------------------------------------------------------------
# DevStoreProvider — LOCAL DEV / SANDBOX ONLY. Not a real purchase path.
# ---------------------------------------------------------------------------
class DevStoreProvider:
	extends StoreProvider

	const RECEIPT_PREFIX := "DEV-SANDBOX."

	func provider_name() -> String:
		return "dev-sandbox"

	func is_available() -> bool:
		# Available for local testing against a dev server; the server's dev
		# verifier is what actually grants. Never used in a production build.
		return true

	func begin_purchase(product) -> PurchaseIntent:
		if product == null or str(product.apple_product_id) == "":
			return PurchaseIntent.fail("invalid product")
		# A deterministic-ish dev transaction id; the server dedupes by it.
		var txn := "dev-%s-%d" % [str(product.sku), Time.get_ticks_msec()]
		var payload := {
			"product_id": str(product.apple_product_id),
			"transaction_id": txn,
			"environment": "sandbox",
			"note": "DEV-SANDBOX receipt — verified by the dev server only, never Apple production.",
		}
		var receipt := RECEIPT_PREFIX + Marshalls.utf8_to_base64(JSON.stringify(payload))
		var body := {
			"platform": "apple",
			"product_id": str(product.apple_product_id),
			"transaction_id": txn,
			"signed_transaction": receipt,
			"environment": "sandbox",
		}
		return PurchaseIntent.success(body)


# ---------------------------------------------------------------------------
# AppleStoreProvider — PRODUCTION STUB. Requires a StoreKit iOS plugin.
# ---------------------------------------------------------------------------
class AppleStoreProvider:
	extends StoreProvider

	func provider_name() -> String:
		return "apple-storekit"

	func is_available() -> bool:
		# Real StoreKit is not wired in this build (reality gate — needs an iOS
		# plugin, App Store Connect products, and a device). Report unavailable
		# rather than silently substituting a mock.
		return false

	func begin_purchase(_product) -> PurchaseIntent:
		return PurchaseIntent.fail(
			"StoreKit purchases are not available in this build (requires the iOS StoreKit plugin + App Store Connect).")
