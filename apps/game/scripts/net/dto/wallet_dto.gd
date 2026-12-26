# WalletDTO — Godot mirror of the token-wallet contracts (SPEC §10), mirroring
# packages/contracts/src/dto/wallet.ts. The wallet is the player/artist view of
# their SERVER-AUTHORITATIVE balances: free promotional credits and purchased
# credits are reported SEPARATELY per token kind (SPEC §10). The client NEVER
# computes or trusts a balance — it only displays what the server returns, and
# spends happen server-side.
class_name WalletDTO
extends RefCounted

# TokenKind (mirror tokens.ts)
const KIND_UPLOAD := "upload"
const KIND_UNLOCK := "unlock"

# EntitlementKind (mirror entitlements.ts)
const ENTITLEMENT_SUPER_UPLOAD := "super_upload"


# One token kind's balance, free vs purchased kept separate (SPEC §10).
# `total` == free_balance + purchased_balance (spend draws free first).
class Balance:
	var kind: String = ""
	var free_balance: int = 0
	var purchased_balance: int = 0
	var total: int = 0

	static func from_dict(d: Dictionary) -> Balance:
		var b := Balance.new()
		b.kind = DtoUtil.s(d, "kind")
		b.free_balance = maxi(0, DtoUtil.i(d, "free_balance"))
		b.purchased_balance = maxi(0, DtoUtil.i(d, "purchased_balance"))
		# Prefer the server total; fall back to the sum if absent.
		b.total = DtoUtil.i(d, "total", b.free_balance + b.purchased_balance)
		return b

	static func zero(kind: String) -> Balance:
		var b := Balance.new()
		b.kind = kind
		return b


# A durable entitlement the account holds (e.g. super-upload).
class Entitlement:
	var entitlement: String = ""
	var active: bool = false
	var granted_at: String = ""  # "" when never granted

	static func from_dict(d: Dictionary) -> Entitlement:
		var e := Entitlement.new()
		e.entitlement = DtoUtil.s(d, "entitlement")
		e.active = DtoUtil.b(d, "active")
		e.granted_at = DtoUtil.sn(d, "granted_at")
		return e


# GET /wallet — the caller's full economy state. Both token kinds always present.
class Wallet:
	var upload: Balance = null
	var unlock: Balance = null
	var entitlements: Array = []  # Array[Entitlement]
	var updated_at: String = ""

	static func from_dict(d: Dictionary) -> Wallet:
		var w := Wallet.new()
		w.upload = Balance.from_dict(DtoUtil.obj(d, "upload")) if d.has("upload") else Balance.zero(WalletDTO.KIND_UPLOAD)
		w.unlock = Balance.from_dict(DtoUtil.obj(d, "unlock")) if d.has("unlock") else Balance.zero(WalletDTO.KIND_UNLOCK)
		w.entitlements.clear()
		for ed in DtoUtil.arr(d, "entitlements"):
			if ed is Dictionary:
				w.entitlements.append(Entitlement.from_dict(ed))
		w.updated_at = DtoUtil.sn(d, "updated_at")
		return w

	# True when the account holds an active entitlement of this kind.
	func has_entitlement(kind: String) -> bool:
		for e in entitlements:
			if e.entitlement == kind and e.active:
				return true
		return false
