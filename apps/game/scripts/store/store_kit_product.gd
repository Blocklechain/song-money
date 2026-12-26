# StoreKitProduct — a PLATFORM-LAYER product descriptor (SPEC §10, §17).
#
# This is what a StoreKit `Product` exposes to the client: the Apple product id,
# a localized display name / price string, and whether it is a consumable (token
# packs) or a non-consumable (durable entitlement such as super-upload). It is
# deliberately NOT a server contract DTO — the authoritative product catalog and
# every grant decision live server-side (`StoreDTO.Product` from GET /iap/products
# + the server's ReceiptVerifier). This type only mirrors the StoreKit storefront
# the device shows, which is why `list_products()` returns it: StoreKit requires
# the client to look products up by id and renders Apple's localized price.
#
# No price math or grant logic lives here — a client price/grant is never trusted
# (SPEC §10). `price_usd_cents` is informational only (what the dev storefront
# simulates); on a real device the storefront's localized `display_price` wins.
class_name StoreKitProduct
extends RefCounted

const TYPE_CONSUMABLE := "consumable"          # token packs (uploads / unlocks)
const TYPE_NON_CONSUMABLE := "non_consumable"  # durable entitlements (super-upload)

var apple_product_id: String = ""
var display_name: String = ""
var description: String = ""
var display_price: String = ""   # localized, e.g. "$1.00" (storefront-formatted)
var price_usd_cents: int = 0     # informational; server catalog is authoritative
var type: String = TYPE_CONSUMABLE

func is_consumable() -> bool:
	return type != TYPE_NON_CONSUMABLE

static func make(apple_product_id: String, display_name: String, display_price: String,
		type := TYPE_CONSUMABLE, price_usd_cents := 0, description := "") -> StoreKitProduct:
	var p := StoreKitProduct.new()
	p.apple_product_id = apple_product_id
	p.display_name = display_name
	p.display_price = display_price
	p.type = type
	p.price_usd_cents = price_usd_cents
	p.description = description
	return p

func to_dict() -> Dictionary:
	return {
		"apple_product_id": apple_product_id,
		"display_name": display_name,
		"description": description,
		"display_price": display_price,
		"price_usd_cents": price_usd_cents,
		"type": type,
	}
