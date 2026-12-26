# AuthDTO — Godot mirror of the auth DTOs (SPEC §14), mirroring
# packages/contracts/src/dto/auth.ts. Phase-1 auth issues the session; the game
# signs in and stores the session locally (user://) so authenticated catalog /
# wallet / unlock / IAP calls carry a bearer token. Passwords never leave the
# device in any response; this mirror has no password field.
class_name AuthDTO
extends RefCounted


# The authenticated user as the API exposes it.
class User:
	var user_id: String = ""
	var username: String = ""
	var email: String = ""
	var email_verified: bool = false
	var is_artist: bool = false
	var created_at: String = ""

	static func from_dict(d: Dictionary) -> User:
		var u := User.new()
		u.user_id = DtoUtil.s(d, "user_id")
		u.username = DtoUtil.s(d, "username")
		u.email = DtoUtil.s(d, "email")
		u.email_verified = DtoUtil.b(d, "email_verified")
		u.is_artist = DtoUtil.b(d, "is_artist")
		u.created_at = DtoUtil.sn(d, "created_at")
		return u

	func to_dict() -> Dictionary:
		return {
			"user_id": user_id,
			"username": username,
			"email": email,
			"email_verified": email_verified,
			"is_artist": is_artist,
			"created_at": created_at,
		}


# Opaque session (mirrors the Supabase session shape). Persisted to user://.
class Session:
	var access_token: String = ""
	var refresh_token: String = ""
	var token_type: String = "bearer"
	var expires_at: int = 0  # unix seconds

	static func from_dict(d: Dictionary) -> Session:
		var s := Session.new()
		s.access_token = DtoUtil.s(d, "access_token")
		s.refresh_token = DtoUtil.s(d, "refresh_token")
		s.token_type = DtoUtil.s(d, "token_type", "bearer")
		s.expires_at = DtoUtil.i(d, "expires_at")
		return s

	func to_dict() -> Dictionary:
		return {
			"access_token": access_token,
			"refresh_token": refresh_token,
			"token_type": token_type,
			"expires_at": expires_at,
		}

	func is_present() -> bool:
		return access_token != ""

	# Best-effort local expiry check (the server remains authoritative).
	func is_expired(now_unix: int) -> bool:
		return expires_at > 0 and now_unix >= expires_at


# Response for signup and signin (AuthResponse): user + session.
class AuthResult:
	var user: User = null
	var session: Session = null

	static func from_dict(d: Dictionary) -> AuthResult:
		var r := AuthResult.new()
		r.user = User.from_dict(DtoUtil.obj(d, "user"))
		r.session = Session.from_dict(DtoUtil.obj(d, "session"))
		return r
