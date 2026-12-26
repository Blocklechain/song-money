# OfflineBackend — DEV / FIXTURE-ONLY stand-in for the song.money API.
#
# ============================================================================
# THIS IS NOT THE SERVER AND IS NOT AUTHORITATIVE.
# ============================================================================
# It lets the game run headlessly and offline (CI, no cloud creds — SPEC §25)
# by serving BUNDLED FIXTURES for read endpoints and by simulating ONLY the
# FREE-GRANT token economy (SPEC §10: 100 free unlock tokens on signup, 1 spent
# per unique unlock, replays never recharge). Every response it returns is
# tagged ApiResult.Source.FIXTURE so the UI/logs can label it honestly.
#
# It DELIBERATELY REFUSES the IAP path: a real Apple purchase can only be
# verified server-side (SPEC §10), so `validate_purchase` here returns an error,
# never a fabricated "granted". Purchases are exercised against a live server +
# StoreKit, never mocked as success.
class_name OfflineBackend
extends RefCounted

# Free signup grants (SPEC §10). Upload grant included for parity; the game is
# player-facing so the unlock grant is what matters for Phase-3 acceptance.
const FREE_UNLOCK_GRANT := 100
const FREE_UPLOAD_GRANT := 10

# Simulated free-grant economy (FREE tokens only — never purchased credit).
var _unlock_free: int = FREE_UNLOCK_GRANT
var _upload_free: int = FREE_UPLOAD_GRANT
var _unlocked: Dictionary = {}   # song_id -> source string
var _fixtures: Dictionary = {}   # path-key -> parsed JSON (lazy cache)

# Restore the pristine signup-grant state (used by tests between cases).
func reset() -> void:
	_unlock_free = FREE_UNLOCK_GRANT
	_upload_free = FREE_UPLOAD_GRANT
	_unlocked.clear()

# ---------------------------------------------------------------------------
# Fixture loading
# ---------------------------------------------------------------------------
func _fixture(name: String) -> Variant:
	if _fixtures.has(name):
		return _fixtures[name]
	var path := "%s/%s.json" % [ApiConfig.FIXTURES_DIR, name]
	if not FileAccess.file_exists(path):
		push_warning("OfflineBackend: missing fixture %s" % path)
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	_fixtures[name] = parsed
	return parsed

# Deep-ish copy so callers (and the economy overlay) never mutate the cache.
func _dup(v: Variant) -> Variant:
	if v is Dictionary:
		return (v as Dictionary).duplicate(true)
	if v is Array:
		return (v as Array).duplicate(true)
	return v

# ---------------------------------------------------------------------------
# Read endpoints (fixtures, with the live unlock overlay applied)
# ---------------------------------------------------------------------------

# GET /catalog — filter/sort the fixture list by the (already-parsed) query.
func catalog_list(query: Dictionary) -> ApiResult:
	var raw = _fixture("catalog_list")
	if not (raw is Dictionary):
		return ApiResult.client_error("internal", "offline catalog fixture unavailable")
	var page: Dictionary = _dup(raw)
	var items: Array = page.get("items", [])
	var out: Array = []
	var q := str(query.get("q", "")).to_lower()
	var genre := str(query.get("genre", ""))
	var difficulty := str(query.get("difficulty", ""))
	var want_unlocked = query.get("unlocked", null)   # bool or null
	var want_free = query.get("free_to_unlock", null) # bool or null
	for it in items:
		if not (it is Dictionary):
			continue
		_overlay_unlock(it)
		if q != "" and not (str(it.get("title", "")).to_lower().contains(q) \
				or str(it.get("artist", {}).get("display_name", "")).to_lower().contains(q)):
			continue
		if genre != "" and str(it.get("genre", "")) != genre:
			continue
		if difficulty != "" and not (it.get("difficulties", []) as Array).has(difficulty):
			continue
		if want_unlocked is bool and bool(it.get("unlock", {}).get("unlocked", false)) != want_unlocked:
			continue
		if want_free is bool and bool(it.get("unlock", {}).get("free_to_unlock", false)) != want_free:
			continue
		out.append(it)
	_sort_items(out, str(query.get("sort", CatalogDTO.SORT_TRENDING)))
	page["items"] = out
	page["nextCursor"] = null
	return ApiResult.success(200, page, ApiResult.Source.FIXTURE)

func _sort_items(items: Array, sort: String) -> void:
	match sort:
		CatalogDTO.SORT_TITLE:
			items.sort_custom(func(a, b): return str(a.get("title", "")) < str(b.get("title", "")))
		CatalogDTO.SORT_ARTIST:
			items.sort_custom(func(a, b): return str(a.get("artist", {}).get("display_name", "")) < str(b.get("artist", {}).get("display_name", "")))
		CatalogDTO.SORT_NEWEST:
			items.sort_custom(func(a, b): return str(a.get("published_at", "")) > str(b.get("published_at", "")))
		_:
			# trending / popularity / most_played — by popularity score desc.
			items.sort_custom(func(a, b): return int(a.get("popularity", {}).get("score", 0)) > int(b.get("popularity", {}).get("score", 0)))

# GET /catalog/:id
func catalog_detail(song_id: String) -> ApiResult:
	var raw = _fixture("catalog_detail")
	if not (raw is Dictionary):
		return ApiResult.client_error("internal", "offline detail fixture unavailable")
	var detail: Dictionary = _dup(raw)
	# Bind the requested id so any song id resolves deterministically offline.
	detail["song_id"] = song_id
	_overlay_unlock(detail)
	return ApiResult.success(200, detail, ApiResult.Source.FIXTURE)

# GET /catalog/:id/preview
func catalog_preview(song_id: String) -> ApiResult:
	var raw = _fixture("catalog_preview")
	if not (raw is Dictionary):
		return ApiResult.client_error("internal", "offline preview fixture unavailable")
	var prev: Dictionary = _dup(raw)
	prev["song_id"] = song_id
	return ApiResult.success(200, prev, ApiResult.Source.FIXTURE)

# GET /iap/products
func store_products() -> ApiResult:
	var raw = _fixture("store_products")
	if not (raw is Dictionary):
		return ApiResult.client_error("internal", "offline store fixture unavailable")
	return ApiResult.success(200, _dup(raw), ApiResult.Source.FIXTURE)

# GET /entitlements
func entitlements() -> ApiResult:
	var raw = _fixture("entitlements")
	if not (raw is Dictionary):
		return ApiResult.success(200, {"entitlements": []}, ApiResult.Source.FIXTURE)
	return ApiResult.success(200, _dup(raw), ApiResult.Source.FIXTURE)

# POST /auth/signin — offline, returns a labelled dev session (no real auth).
func signin() -> ApiResult:
	var raw = _fixture("auth")
	if not (raw is Dictionary):
		return ApiResult.client_error("internal", "offline auth fixture unavailable")
	return ApiResult.success(200, _dup(raw), ApiResult.Source.FIXTURE)

# ---------------------------------------------------------------------------
# Economy (FREE-GRANT tokens only — SPEC §10)
# ---------------------------------------------------------------------------

# GET /wallet — computed from the simulated free-grant economy.
func wallet() -> ApiResult:
	return ApiResult.success(200, _wallet_dict(), ApiResult.Source.FIXTURE)

func _wallet_dict() -> Dictionary:
	return {
		"upload": _balance_dict(WalletDTO.KIND_UPLOAD, _upload_free, 0),
		"unlock": _balance_dict(WalletDTO.KIND_UNLOCK, _unlock_free, 0),
		"entitlements": [],
		"updated_at": Time.get_datetime_string_from_system(true) + "Z",
	}

func _balance_dict(kind: String, free_bal: int, purchased: int) -> Dictionary:
	return {
		"kind": kind,
		"free_balance": free_bal,
		"purchased_balance": purchased,
		"total": free_bal + purchased,
	}

# POST /unlocks — spend ONE free unlock token (idempotent per song; replays
# never recharge — SPEC §10). Draws from the free bucket only in offline sim.
func unlock(song_id: String) -> ApiResult:
	if song_id == "":
		return ApiResult.failure(400, "bad_request", "song_id required", ApiResult.Source.FIXTURE)
	if _unlocked.has(song_id):
		# Idempotent replay — NO token spent.
		return ApiResult.success(200, _unlock_result(song_id, true), ApiResult.Source.FIXTURE)
	if _unlock_free <= 0:
		return ApiResult.failure(422, "unprocessable", "insufficient unlock tokens", ApiResult.Source.FIXTURE)
	_unlock_free -= 1
	_unlocked[song_id] = CatalogDTO.UNLOCK_SOURCE_TOKEN
	return ApiResult.success(201, _unlock_result(song_id, false), ApiResult.Source.FIXTURE)

func _unlock_result(song_id: String, already: bool) -> Dictionary:
	return {
		"song_id": song_id,
		"unlocked": true,
		"source": _unlocked.get(song_id, CatalogDTO.UNLOCK_SOURCE_TOKEN),
		"already_unlocked": already,
		"unlock_balance": _balance_dict(WalletDTO.KIND_UNLOCK, _unlock_free, 0),
		"created_at": Time.get_datetime_string_from_system(true) + "Z",
	}

func is_unlocked(song_id: String) -> bool:
	return _unlocked.has(song_id)

func unlock_token_balance() -> int:
	return _unlock_free

# Apply the live unlock overlay onto a fixture song/detail dict so the caller
# sees their own unlock state (SPEC §8 "unlock reflects the caller").
func _overlay_unlock(song: Dictionary) -> void:
	var sid := str(song.get("song_id", ""))
	if not (song.get("unlock", null) is Dictionary):
		song["unlock"] = {"unlocked": false, "source": null, "free_to_unlock": false}
	if _unlocked.has(sid):
		song["unlock"]["unlocked"] = true
		song["unlock"]["source"] = _unlocked[sid]
