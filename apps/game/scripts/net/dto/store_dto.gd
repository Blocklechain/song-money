# StoreDTO — Godot mirror of the IAP store + verification contracts (SPEC §10),
# mirroring packages/contracts/src/dto/store.ts.
#
# ALL digital purchases are Apple IAP ONLY — no crypto, no external payment path
# (SPEC §10). A client "purchase succeeded" flag is NEVER trusted: the receipt is
# verified SERVER-SIDE and grants are deduped by Apple transaction id. These are
# read-only views; the `ValidateResult.result` field comes from the server's
# verifier, never fabricated on the client (see StoreProvider for the seam).
class_name StoreDTO
extends RefCounted

# IapResult (mirror store.ts)
const RESULT_GRANTED := "granted"
const RESULT_DUPLICATE := "duplicate"
const RESULT_INVALID := "invalid"
const RESULT_REFUNDED := "refunded"
const RESULT_REVOKED := "revoked"


# A purchasable product (GET /iap/products). Mirrors `token_products`: either a
# token `kind`+`token_amount` OR a durable `entitlement`, never both.
class Product:
	var sku: String = ""
	var apple_product_id: String = ""
	var kind: String = ""         # TokenKind or "" when this is an entitlement product
	var entitlement: String = ""  # EntitlementKind or "" when this grants tokens
	var token_amount: int = 0
	var price_usd_cents: int = 0
	var price_display: String = ""
	var title: String = ""
	var description: String = ""
	var active: bool = true

	static func from_dict(d: Dictionary) -> Product:
		var p := Product.new()
		p.sku = DtoUtil.s(d, "sku")
		p.apple_product_id = DtoUtil.s(d, "apple_product_id")
		p.kind = DtoUtil.sn(d, "kind")
		p.entitlement = DtoUtil.sn(d, "entitlement")
		p.token_amount = maxi(0, DtoUtil.i(d, "token_amount"))
		p.price_usd_cents = maxi(0, DtoUtil.i(d, "price_usd_cents"))
		p.price_display = DtoUtil.s(d, "price_display")
		p.title = DtoUtil.s(d, "title")
		p.description = DtoUtil.s(d, "description")
		p.active = DtoUtil.b(d, "active", true)
		return p

	func is_entitlement() -> bool:
		return entitlement != ""


# GET /iap/products — the active product catalog. (Named StoreCatalog so it does
# not collide with the `Catalog` autoload singleton.)
class StoreCatalog:
	var products: Array = []  # Array[Product]

	static func from_dict(d: Dictionary) -> StoreCatalog:
		var c := StoreCatalog.new()
		c.products.clear()
		for pd in DtoUtil.arr(d, "products"):
			if pd is Dictionary:
				c.products.append(Product.from_dict(pd))
		return c


# What a verified purchase credited (empty fields = not that kind of grant).
class Grant:
	var kind: String = ""
	var token_amount: int = 0
	var entitlement: String = ""

	static func from_dict(d: Dictionary) -> Grant:
		var g := Grant.new()
		g.kind = DtoUtil.sn(d, "kind")
		g.token_amount = maxi(0, DtoUtil.i(d, "token_amount"))
		g.entitlement = DtoUtil.sn(d, "entitlement")
		return g


# POST /iap/validate response. `wallet` reflects balances AFTER a grant and is
# null (here: has_wallet == false) when nothing changed (duplicate/invalid/reversal).
class ValidateResult:
	var valid: bool = false
	var result: String = StoreDTO.RESULT_INVALID
	var product_id: String = ""
	var transaction_id: String = ""
	var purchase_id: String = ""
	var granted: Grant = null
	var has_grant: bool = false
	var wallet: WalletDTO.Wallet = null
	var has_wallet: bool = false

	static func from_dict(d: Dictionary) -> ValidateResult:
		var r := ValidateResult.new()
		r.valid = DtoUtil.b(d, "valid")
		r.result = DtoUtil.s(d, "result", StoreDTO.RESULT_INVALID)
		r.product_id = DtoUtil.s(d, "product_id")
		r.transaction_id = DtoUtil.s(d, "transaction_id")
		r.purchase_id = DtoUtil.sn(d, "purchase_id")
		r.has_grant = DtoUtil.has_value(d, "granted")
		if r.has_grant:
			r.granted = Grant.from_dict(DtoUtil.obj(d, "granted"))
		r.has_wallet = DtoUtil.has_value(d, "wallet")
		if r.has_wallet:
			r.wallet = WalletDTO.Wallet.from_dict(DtoUtil.obj(d, "wallet"))
		return r
