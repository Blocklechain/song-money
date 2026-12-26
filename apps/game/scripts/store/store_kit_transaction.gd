# StoreKitTransaction — the result of a StoreKit purchase/restore, in the shape
# the SERVER needs to verify it (SPEC §10, §17).
#
# A transaction is only ever a RECEIPT CARRIER. It never asserts that a purchase
# "succeeded" in any way the client is allowed to act on — the sole trusted
# outcome is what the server's ReceiptVerifier returns from POST /iap/validate
# (SPEC §10: never trust a client success flag). `to_validate_body()` produces the
# `IapValidateRequest` body (mirrors packages/contracts/src/dto/store.ts:
# IapValidateRequest) that `ApiClient.validate_purchase` submits.
#
# `is_sandbox` is surfaced loudly so a DEV/sandbox transaction can never be
# mistaken for, or displayed as, a real Apple production purchase.
class_name StoreKitTransaction
extends RefCounted

const ENV_SANDBOX := "sandbox"
const ENV_PRODUCTION := "production"

# A clearly-labelled dev receipt prefix the server's DevReceiptVerifier accepts
# (services/api/src/modules/iap/verifier.ts). base64url(JSON) follows the dot.
const DEV_RECEIPT_PREFIX := "DEV-SANDBOX."

var product_id: String = ""               # Apple product id
var transaction_id: String = ""           # StoreKit transaction id (server dedupes by it)
var original_transaction_id: String = ""  # set for renewals / restores; "" otherwise
var signed_transaction: String = ""       # StoreKit 2 JWS, or a DEV-SANDBOX.<base64url> receipt
var environment: String = ENV_SANDBOX
var is_sandbox: bool = true               # true for the dev adapter AND Apple's sandbox
var restored: bool = false                # produced by restore() rather than a fresh purchase

func is_production() -> bool:
	return environment == ENV_PRODUCTION

# The POST /iap/validate request body (IapValidateRequest). Only non-empty
# optional fields are included so the server's zod schema accepts it.
func to_validate_body() -> Dictionary:
	var body := {
		"platform": "apple",  # Apple IAP ONLY (SPEC §10) — no crypto / external path
		"product_id": product_id,
		"transaction_id": transaction_id,
		"signed_transaction": signed_transaction,
		"environment": environment,
	}
	if original_transaction_id != "":
		body["original_transaction_id"] = original_transaction_id
	return body

func describe() -> String:
	var tag := "SANDBOX" if is_sandbox else "PRODUCTION"
	return "[%s] txn=%s product=%s restored=%s" % [tag, transaction_id, product_id, str(restored)]

# ---------------------------------------------------------------------------
# Builders
# ---------------------------------------------------------------------------

# Build a clearly-labelled DEV/sandbox transaction whose `signed_transaction` is a
# `DEV-SANDBOX.<base64url(json)>` receipt the dev server verifier accepts. This is
# NOT, and cannot be, a real Apple grant (reality gate) — it only lets the
# purchase -> /iap/validate -> wallet loop run locally without Apple (SPEC §10).
static func new_dev_sandbox(product_id: String, transaction_id: String,
		original_transaction_id := "", restored := false) -> StoreKitTransaction:
	var payload := {
		"product_id": product_id,
		"transaction_id": transaction_id,
		"note": "DEV-SANDBOX receipt — accepted by the dev server verifier ONLY, never Apple production.",
	}
	if original_transaction_id != "":
		payload["original_transaction_id"] = original_transaction_id
	var t := StoreKitTransaction.new()
	t.product_id = product_id
	t.transaction_id = transaction_id
	t.original_transaction_id = original_transaction_id
	t.signed_transaction = DEV_RECEIPT_PREFIX + _b64url_encode(JSON.stringify(payload))
	t.environment = ENV_SANDBOX
	t.is_sandbox = true
	t.restored = restored
	return t

# ---------------------------------------------------------------------------
# base64url codec — matches Node's Buffer.from(b64, "base64url") on the server.
# Godot's Marshalls uses STANDARD base64 (+ / =); base64url is - _ and no padding.
# ---------------------------------------------------------------------------
static func _b64url_encode(text: String) -> String:
	var std := Marshalls.utf8_to_base64(text)
	return std.replace("+", "-").replace("/", "_").replace("=", "")

static func _b64url_decode(b64url: String) -> String:
	var std := b64url.replace("-", "+").replace("_", "/")
	var pad := std.length() % 4
	if pad == 2:
		std += "=="
	elif pad == 3:
		std += "="
	return Marshalls.base64_to_utf8(std)
