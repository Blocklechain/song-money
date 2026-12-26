# EconomyDTO — Godot mirror of the unlock + entitlement/publish contracts
# (SPEC §10), mirroring packages/contracts/src/dto/unlocks.ts and
# packages/contracts/src/dto/entitlements.ts.
#
# Unlock: a player spends ONE unlock token to unlock a song permanently; the
# unlock is idempotent per (user, song) — replays never cost another token
# (SPEC §10). The server owns the spend and the authoritative balance; the
# client only renders the outcome.
class_name EconomyDTO
extends RefCounted

# PublishConsumeVia (mirror entitlements.ts)
const CONSUME_UPLOAD_TOKEN := "upload_token"
const CONSUME_NONE := "none"


# POST /unlocks response.
class UnlockResult:
	var song_id: String = ""
	var unlocked: bool = true
	var source: String = CatalogDTO.UNLOCK_SOURCE_TOKEN
	var already_unlocked: bool = false
	var unlock_balance: WalletDTO.Balance = null
	var created_at: String = ""

	static func from_dict(d: Dictionary) -> UnlockResult:
		var r := UnlockResult.new()
		r.song_id = DtoUtil.s(d, "song_id")
		r.unlocked = DtoUtil.b(d, "unlocked", true)
		r.source = DtoUtil.s(d, "source", CatalogDTO.UNLOCK_SOURCE_TOKEN)
		r.already_unlocked = DtoUtil.b(d, "already_unlocked")
		r.unlock_balance = WalletDTO.Balance.from_dict(DtoUtil.obj(d, "unlock_balance"))
		r.created_at = DtoUtil.sn(d, "created_at")
		return r


# A durable super-upload entitlement row (mirrors `purchase_entitlements`).
class SuperUpload:
	var user_id: String = ""
	var entitlement: String = WalletDTO.ENTITLEMENT_SUPER_UPLOAD
	var active: bool = false
	var purchase_id: String = ""
	var created_at: String = ""

	static func from_dict(d: Dictionary) -> SuperUpload:
		var e := SuperUpload.new()
		e.user_id = DtoUtil.s(d, "user_id")
		e.entitlement = DtoUtil.s(d, "entitlement", WalletDTO.ENTITLEMENT_SUPER_UPLOAD)
		e.active = DtoUtil.b(d, "active")
		e.purchase_id = DtoUtil.sn(d, "purchase_id")
		e.created_at = DtoUtil.sn(d, "created_at")
		return e


# GET /entitlements/publish-eligibility/:songId — can this artist publish now,
# and will it cost a token? (artist-facing; present in the game for parity.)
class PublishEligibility:
	var song_id: String = ""
	var can_publish: bool = false
	var requires_token: bool = false
	var has_super_upload: bool = false
	var upload_balance: WalletDTO.Balance = null
	var consume_via: String = EconomyDTO.CONSUME_NONE
	var reason: String = ""

	static func from_dict(d: Dictionary) -> PublishEligibility:
		var e := PublishEligibility.new()
		e.song_id = DtoUtil.s(d, "song_id")
		e.can_publish = DtoUtil.b(d, "can_publish")
		e.requires_token = DtoUtil.b(d, "requires_token")
		e.has_super_upload = DtoUtil.b(d, "has_super_upload")
		e.upload_balance = WalletDTO.Balance.from_dict(DtoUtil.obj(d, "upload_balance"))
		e.consume_via = DtoUtil.s(d, "consume_via", EconomyDTO.CONSUME_NONE)
		e.reason = DtoUtil.sn(d, "reason")
		return e


# POST /entitlements/publish — result of publishing a ready song.
class PublishResult:
	var song_id: String = ""
	var status: String = ""
	var published_at: String = ""
	var token_consumed: bool = false
	var consume_via: String = EconomyDTO.CONSUME_NONE
	var upload_balance: WalletDTO.Balance = null

	static func from_dict(d: Dictionary) -> PublishResult:
		var r := PublishResult.new()
		r.song_id = DtoUtil.s(d, "song_id")
		r.status = DtoUtil.s(d, "status")
		r.published_at = DtoUtil.sn(d, "published_at")
		r.token_consumed = DtoUtil.b(d, "token_consumed")
		r.consume_via = DtoUtil.s(d, "consume_via", EconomyDTO.CONSUME_NONE)
		r.upload_balance = WalletDTO.Balance.from_dict(DtoUtil.obj(d, "upload_balance"))
		return r
