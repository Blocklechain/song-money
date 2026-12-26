# ApiClient (autoload `Api`) — the game's single HTTP gateway to the song.money
# REST API (SPEC §17). Phase-3 foundation: catalog, wallet, unlocks, IAP store +
# verification, entitlements/publish, plus Phase-1 auth sign-in/out with a session
# persisted to user:// so authenticated calls carry a bearer token (SPEC §14).
#
# Design:
#   * Every call returns an `ApiResult` (ok/status/code/message/data/source).
#     DTO mirrors parse `result.data` — the Catalog/Economy seams expose the
#     typed facade.
#   * The base URL comes from `ApiConfig` (env → user override → LOCAL-DEV
#     default http://localhost:8787). Clearly labelled; never a hard-coded prod URL.
#   * OFFLINE / FIXTURE mode (ApiConfig.offline_mode) serves bundled fixtures via
#     `OfflineBackend` for headless tests + offline dev — tagged Source.FIXTURE.
#     It is NEVER a silent mock of a real purchase: `validate_purchase` is
#     REFUSED offline (Apple receipts verify server-side only — SPEC §10).
#
# No `class_name` (collides with the autoload global `Api`). Access as `Api`.
extends Node

signal session_changed(signed_in: bool)

const SESSION_PATH := "user://session.json"

var _config: ApiConfig = null
var _offline: OfflineBackend = null
var _session: AuthDTO.Session = null
var _user: AuthDTO.User = null
var _initialised: bool = false

func _ready() -> void:
	_ensure_init()

func _ensure_init() -> void:
	if _initialised:
		return
	_initialised = true
	_config = ApiConfig.load_default()
	_offline = OfflineBackend.new()
	_session = AuthDTO.Session.new()
	_user = AuthDTO.User.new()
	_load_session()
	var mode := "OFFLINE/FIXTURE" if _config.offline_mode else "network"
	print("[Api] base_url=%s mode=%s signed_in=%s" % [_config.base_url, mode, is_signed_in()])

# ---------------------------------------------------------------------------
# Config / session surface (public)
# ---------------------------------------------------------------------------
func config() -> ApiConfig:
	_ensure_init()
	return _config

func base_url() -> String:
	_ensure_init()
	return _config.base_url

# Swap config (tests / dev). Resets the offline economy sim when enabling it.
func configure(cfg: ApiConfig) -> void:
	_ensure_init()
	_config = cfg
	if _config.offline_mode:
		_offline.reset()

func set_offline(enabled: bool) -> void:
	_ensure_init()
	_config.offline_mode = enabled
	if enabled:
		_offline.reset()

func is_offline() -> bool:
	_ensure_init()
	return _config.offline_mode

# The DEV/FIXTURE backend (tests inspect its simulated free-grant economy).
func offline_backend() -> OfflineBackend:
	_ensure_init()
	return _offline

func is_signed_in() -> bool:
	_ensure_init()
	return _session != null and _session.is_present()

func current_user() -> AuthDTO.User:
	_ensure_init()
	return _user

func access_token() -> String:
	_ensure_init()
	return _session.access_token if _session != null else ""

# ---------------------------------------------------------------------------
# Auth
# ---------------------------------------------------------------------------
func sign_in(identifier: String, password: String) -> ApiResult:
	_ensure_init()
	var res: ApiResult
	if _config.offline_mode:
		res = _offline.signin()
	else:
		res = await _request(HTTPClient.METHOD_POST, "/auth/signin",
			{}, {"identifier": identifier, "password": password}, false, false)
	if res.ok:
		_apply_auth(AuthDTO.AuthResult.from_dict(res.data))
	return res

# accept_terms is the App-Store / legal gate (SPEC §15): the server rejects
# signup (403) unless the user has affirmatively accepted the current Terms +
# Privacy versions. The in-game signup screen must collect this consent and
# pass true; it defaults false so the method can never silently fake consent.
func sign_up(username: String, email: String, password: String, accept_terms: bool = false) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		var res := _offline.signin()
		if res.ok:
			_apply_auth(AuthDTO.AuthResult.from_dict(res.data))
		return res
	var r := await _request(HTTPClient.METHOD_POST, "/auth/signup",
		{}, {"username": username, "email": email, "password": password, "accept_terms": accept_terms}, false, false)
	if r.ok:
		_apply_auth(AuthDTO.AuthResult.from_dict(r.data))
	return r

func sign_out() -> ApiResult:
	_ensure_init()
	var res := ApiResult.success(200, {"signed_out": true}, ApiResult.Source.CLIENT)
	if not _config.offline_mode and is_signed_in():
		res = await _request(HTTPClient.METHOD_POST, "/auth/signout", {}, null, true)
	_clear_session()
	return res

# ---------------------------------------------------------------------------
# Catalog (SPEC §8) — optional auth (personalises `unlock` for the caller)
# ---------------------------------------------------------------------------
func get_catalog(query: Dictionary = {}) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.catalog_list(query)
	return await _request(HTTPClient.METHOD_GET, "/catalog", query, null, false)

func get_song(song_id: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.catalog_detail(song_id)
	return await _request(HTTPClient.METHOD_GET, "/catalog/%s" % song_id, {}, null, false)

func get_preview(song_id: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.catalog_preview(song_id)
	return await _request(HTTPClient.METHOD_GET, "/catalog/%s/preview" % song_id, {}, null, false, false)

# ---------------------------------------------------------------------------
# Wallet / unlocks (SPEC §10) — bearer required
# ---------------------------------------------------------------------------
func get_wallet() -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		if not is_signed_in():
			return ApiResult.client_error("unauthorized", "sign in to view your wallet")
		return _offline.wallet()
	return await _request(HTTPClient.METHOD_GET, "/wallet", {}, null, true)

func unlock_song(song_id: String, idempotency_key: String = "") -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		if not is_signed_in():
			return ApiResult.client_error("unauthorized", "sign in to unlock songs")
		return _offline.unlock(song_id)
	var body := {"song_id": song_id}
	if idempotency_key != "":
		body["idempotency_key"] = idempotency_key
	return await _request(HTTPClient.METHOD_POST, "/unlocks", {}, body, true)

# ---------------------------------------------------------------------------
# Store & IAP (SPEC §10)
# ---------------------------------------------------------------------------
func get_store_products() -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.store_products()
	return await _request(HTTPClient.METHOD_GET, "/iap/products", {}, null, false)

# Submit a StoreKit receipt for SERVER-SIDE verification (SPEC §10). The request
# body is produced by the StoreProvider seam (the real StoreKit transaction, or a
# clearly-labelled DEV-SANDBOX receipt against a dev server). This client NEVER
# decides the outcome — the server's verifier does. Refused in offline mode so a
# purchase is never faked as success without Apple + a live server.
func validate_purchase(request_body: Dictionary) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return ApiResult.client_error("unprocessable",
			"IAP verification is unavailable in OFFLINE/FIXTURE mode; it requires a live server + StoreKit (SPEC §10).")
	return await _request(HTTPClient.METHOD_POST, "/iap/validate", {}, request_body, true)

# ---------------------------------------------------------------------------
# Entitlements & publish (SPEC §10) — artist-facing, present for parity
# ---------------------------------------------------------------------------
func get_entitlements() -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		if not is_signed_in():
			return ApiResult.client_error("unauthorized", "sign in to view entitlements")
		return _offline.entitlements()
	return await _request(HTTPClient.METHOD_GET, "/entitlements", {}, null, true)

func get_publish_eligibility(song_id: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return ApiResult.client_error("unprocessable", "publish eligibility requires a live server")
	return await _request(HTTPClient.METHOD_GET, "/entitlements/publish-eligibility/%s" % song_id, {}, null, true)

func publish_song(song_id: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return ApiResult.client_error("unprocessable", "publishing requires a live server")
	return await _request(HTTPClient.METHOD_POST, "/entitlements/publish", {}, {"song_id": song_id}, true)

# ---------------------------------------------------------------------------
# Phase-4 ranked sessions / scores (SPEC §16) — bearer required.
#
# Ranked integrity is SERVER-authoritative: a ranked session is opened, its
# chart is pinned server-side, and the score is recomputed from submitted events
# against that chart (SPEC §16). Both WRITES are REFUSED in OFFLINE/FIXTURE mode
# — a ranked session or submission must never be fabricated without a live server
# (the same honesty rule as validate_purchase). Opening a session and submitting
# a score are the only Phase-4 calls made during a play loop, and only at the
# edges (play start / completion), never per-note (SPEC §16/§20).
# ---------------------------------------------------------------------------
func open_ranked_session(song_id: String, difficulty: String, chart_version: int) -> ApiResult:
	_ensure_init()
	if not is_signed_in():
		return ApiResult.client_error("unauthorized", "sign in to play ranked")
	if _config.offline_mode:
		return ApiResult.client_error("unprocessable",
			"ranked sessions require a live server (chart is pinned + score recomputed server-side, SPEC §16); unavailable in OFFLINE/FIXTURE mode.")
	var body := {"song_id": song_id, "difficulty": difficulty, "chart_version": chart_version}
	return await _request(HTTPClient.METHOD_POST, "/sessions", {}, body, true)

func get_ranked_session(session_id: String) -> ApiResult:
	_ensure_init()
	if not is_signed_in():
		return ApiResult.client_error("unauthorized", "sign in to read a ranked session")
	if _config.offline_mode:
		return ApiResult.client_error("unprocessable", "ranked sessions require a live server (SPEC §16)")
	return await _request(HTTPClient.METHOD_GET, "/sessions/%s" % session_id, {}, null, true)

# Submit the one allowed result for a ranked session. `input_events` is an array
# of {lane, t_ms} dicts (the recorded tap log); `client_reported` is the client's
# own result dict (comparison only). The server replays the events and returns the
# AUTHORITATIVE recomputed score + ranking disposition (SubmissionResult).
func submit_score(session_id: String, input_events: Array, client_reported: Dictionary) -> ApiResult:
	_ensure_init()
	if not is_signed_in():
		return ApiResult.client_error("unauthorized", "sign in to submit a ranked score")
	if _config.offline_mode:
		return ApiResult.client_error("unprocessable",
			"ranked score submission is recomputed + ranked server-side (SPEC §16); unavailable in OFFLINE/FIXTURE mode.")
	var body := {
		"session_id": session_id,
		"input_events": input_events,
		"client_reported": client_reported,
	}
	return await _request(HTTPClient.METHOD_POST, "/scores", {}, body, true)

# ---------------------------------------------------------------------------
# Phase-4 leaderboard reads (SPEC §16/§21) — PUBLIC (no auth).
#
# These power the in-game boards and player profiles. Reads are safe offline:
# bundled fixtures are served (labelled Source.FIXTURE) so the UI renders in
# headless/offline dev, exactly like the catalog reads. Flagged/removed entries
# are already hidden by the server, so the client renders what it is given.
# ---------------------------------------------------------------------------
func get_leaderboard(query: Dictionary = {}) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline_fixture("leaderboard_global")
	return await _request(HTTPClient.METHOD_GET, "/leaderboards", query, null, false)

func get_player_profile(handle: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline_fixture("player_profile")
	return await _request(HTTPClient.METHOD_GET, "/leaderboards/players/%s" % handle, {}, null, false)

func get_shareable_result(submission_id: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline_fixture("shareable_result")
	return await _request(HTTPClient.METHOD_GET, "/scores/%s/share" % submission_id, {}, null, false)

# Load a bundled fixture JSON object and wrap it as a Source.FIXTURE ApiResult
# (for OFFLINE/FIXTURE leaderboard reads + headless tests). A missing/invalid
# fixture degrades to a labelled client error rather than crashing a scene.
func _offline_fixture(name: String) -> ApiResult:
	var path := "%s/%s.json" % [ApiConfig.FIXTURES_DIR, name]
	if not FileAccess.file_exists(path):
		return ApiResult.client_error("not_found", "offline fixture missing: %s" % name)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ApiResult.client_error("internal", "could not open fixture: %s" % name)
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		return ApiResult.success(200, parsed, ApiResult.Source.FIXTURE)
	return ApiResult.client_error("internal", "fixture is not a JSON object: %s" % name)

# ---------------------------------------------------------------------------
# Phase-5 progression / achievements / challenges reads (SPEC §9) — READ-ONLY.
#
# Progression (XP/levels/ranks/stars/achievements/challenges) is SERVER-
# AUTHORITATIVE and awarded ONLY on an ACCEPTED ranked submission (SPEC §9/§16):
# the AWARD itself rides back inside the `submit_score` response, so there is NO
# client write endpoint here by design — these are the four read endpoints that
# back the progression / achievements / challenges screens.
#
#   GET /progression/me        — the caller's progression (auth required).
#   GET /progression/:handle   — a public profile's progression (no auth).
#   GET /achievements          — catalog + the caller's unlock state (optional auth).
#   GET /challenges            — current daily/weekly challenges (optional auth).
#
# Reads are safe offline: bundled fixtures are served (labelled Source.FIXTURE)
# so the screens render in headless/offline dev, exactly like the catalog +
# leaderboard reads. `/progression/me` still requires a signed-in session even
# offline (it is the caller's own record).
# ---------------------------------------------------------------------------
func get_progression() -> ApiResult:
	_ensure_init()
	if not is_signed_in():
		return ApiResult.client_error("unauthorized", "sign in to view your progression")
	if _config.offline_mode:
		return _offline_fixture("progression_me")
	return await _request(HTTPClient.METHOD_GET, "/progression/me", {}, null, true)

func get_player_progression(handle: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline_fixture("progression_me")
	return await _request(HTTPClient.METHOD_GET, "/progression/%s" % handle, {}, null, false)

func get_achievements() -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline_fixture("achievements")
	return await _request(HTTPClient.METHOD_GET, "/achievements", {}, null, false)

func get_challenges() -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline_fixture("challenges")
	return await _request(HTTPClient.METHOD_GET, "/challenges", {}, null, false)

# ---------------------------------------------------------------------------
# World Tour board meta (SPEC §9; docs/design/world-tour-meta.md). Every write is
# server-authoritative (migration 0011 RPCs); in OFFLINE/FIXTURE mode a local
# board (OfflineBackend) stands in so dev + headless play works without a server.
# ---------------------------------------------------------------------------
func get_tour_cities() -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_cities()
	return await _request(HTTPClient.METHOD_GET, "/tour/cities", {}, null, false)

func tour_sync() -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_sync()
	return await _request(HTTPClient.METHOD_GET, "/tour/sync", {}, null, true)

func tour_move(nonce: int, tap_accuracy: float) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_move(nonce, tap_accuracy)
	return await _request(HTTPClient.METHOD_POST, "/tour/move", {},
		{"nonce": nonce, "tapAccuracy": tap_accuracy}, true)

func tour_resolve_gig(submission_id: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_resolve_gig(submission_id)
	return await _request(HTTPClient.METHOD_POST, "/tour/gig", {},
		{"submissionId": submission_id}, true)

func tour_open_chest(chest_id: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_open_chest(chest_id)
	return await _request(HTTPClient.METHOD_POST, "/tour/chest/%s/open" % chest_id, {}, null, true)

func tour_claim_milestone(index: int) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_claim_milestone(index)
	return await _request(HTTPClient.METHOD_POST, "/tour/milestone", {}, {"index": index}, true)

func tour_travel() -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_travel()
	return await _request(HTTPClient.METHOD_POST, "/tour/travel", {}, null, true)

# --- World Tour async PvP-lite (v1) ----------------------------------------
func tour_post_challenge(submission_id: String, expires_in_hours: int = 48) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_post_challenge(submission_id, expires_in_hours)
	return await _request(HTTPClient.METHOD_POST, "/tour/challenge", {},
		{"submissionId": submission_id, "expiresInHours": expires_in_hours}, true)

func tour_list_challenges(song_id: String = "", city_id: String = "") -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_list_challenges(song_id, city_id)
	var query := {}
	if song_id != "":
		query["songId"] = song_id
	if city_id != "":
		query["cityId"] = city_id
	return await _request(HTTPClient.METHOD_GET, "/tour/challenges", query, null, true)

func tour_record_attempt(challenge_id: String, submission_id: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_record_attempt(challenge_id, submission_id)
	return await _request(HTTPClient.METHOD_POST, "/tour/challenge/%s/attempt" % challenge_id, {},
		{"submissionId": submission_id}, true)

func tour_list_coop() -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_list_coop()
	return await _request(HTTPClient.METHOD_GET, "/tour/coop", {}, null, true)

func tour_contribute_coop(event_id: String, submission_id: String) -> ApiResult:
	_ensure_init()
	if _config.offline_mode:
		return _offline.tour_contribute_coop(event_id, submission_id)
	return await _request(HTTPClient.METHOD_POST, "/tour/coop/%s/contribute" % event_id, {},
		{"submissionId": submission_id}, true)

# ---------------------------------------------------------------------------
# Analytics beacon (SPEC §12, PHASE6 §1). Records ONE client-originated event
# occurrence to POST /analytics/events — the server stamps time + acting user and
# never trusts a client total. The ONLY genuinely client-side kinds are the
# Spotify/SoundCloud link clicks (SPEC §13): a pasted public link + a fired beacon,
# with NO Spotify/SoundCloud API, OAuth, or credentials. Fire-and-forget: a telemetry
# failure must never affect the UI, and it is a safe no-op in OFFLINE/FIXTURE mode.
func record_analytics_event(kind: String, song_id: String = "", artist_id: String = "") -> void:
	_ensure_init()
	if _config.offline_mode:
		return
	var body := {"kind": kind}
	if song_id != "":
		body["song_id"] = song_id
	if artist_id != "":
		body["artist_id"] = artist_id
	# Auth is OPTIONAL on this endpoint; send the bearer when present so the server
	# can attribute a unique listener, but never require it.
	await _request(HTTPClient.METHOD_POST, "/analytics/events", {}, body, false)

# ---------------------------------------------------------------------------
# Phase-7 UGC safety — content reports + user blocking (SPEC §15; Apple
# App-Store Guideline 1.2). These are the client halves of the moderation
# controls every app with user-generated content must ship.
#
#   POST /reports              file a content report (song/campaign/artist/USER)
#   POST /moderation/blocks    block another user (hidden from the viewer's reads)
#   DELETE /moderation/blocks/:id  unblock a user
#
# Both are SERVER-AUTHORITATIVE writes: the server records the report into its
# moderation queue and persists + honors the block in read paths — the client
# only files the intent and reflects the result (SPEC §15/§27). Like
# validate_purchase / ranked writes they are REFUSED (never faked) in
# OFFLINE/FIXTURE mode, and require an authenticated principal — the server
# attributes the reporter/blocker from the session, never from the body.
# ---------------------------------------------------------------------------

# Valid report target kinds + reasons. These MIRROR the contract enums in
# packages/contracts/src/dto/moderation.ts (ReportKind + ReportReason) exactly,
# so the report dialog + the POST body stay in lockstep with the server.
const REPORT_KINDS := ["song", "campaign", "artist", "user"]
const REPORT_REASONS := ["copyright", "inappropriate_content", "spam", "impersonation", "other"]

# Build the POST /reports body (CreateReportInput). PURE — unit-tested without a
# socket so the dialog → payload mapping is verified directly. `details` is
# trimmed and omitted when blank (it is optional in the contract).
static func report_body(kind: String, target_id: String, reason: String, details: String = "") -> Dictionary:
	var body := {"kind": kind, "target_id": target_id, "reason": reason}
	if details.strip_edges() != "":
		body["details"] = details.strip_edges()
	return body

# File a content report (POST /reports → CreateReportResponse). Refused offline.
func report_content(kind: String, target_id: String, reason: String, details: String = "") -> ApiResult:
	_ensure_init()
	if not is_signed_in():
		return ApiResult.client_error("unauthorized", "sign in to report content")
	if _config.offline_mode:
		return ApiResult.client_error("unprocessable",
			"reporting enters a server-side moderation queue (SPEC §15); unavailable in OFFLINE/FIXTURE mode.")
	return await _request(HTTPClient.METHOD_POST, "/reports", {},
		report_body(kind, target_id, reason, details), true)

# Block another user (POST /moderation/blocks → BlockResponse). The server hides
# the blocked user's content/interactions from the viewer's reads (SPEC §15).
# Refused offline (never a silent mock of a moderation action).
func block_user(user_id: String) -> ApiResult:
	_ensure_init()
	if not is_signed_in():
		return ApiResult.client_error("unauthorized", "sign in to block a user")
	if _config.offline_mode:
		return ApiResult.client_error("unprocessable",
			"blocking is applied + honored server-side (SPEC §15); unavailable in OFFLINE/FIXTURE mode.")
	return await _request(HTTPClient.METHOD_POST, "/moderation/blocks", {},
		{"blocked_user_id": user_id}, true)

# Unblock a user (DELETE /moderation/blocks/:userId → UnblockResponse).
func unblock_user(user_id: String) -> ApiResult:
	_ensure_init()
	if not is_signed_in():
		return ApiResult.client_error("unauthorized", "sign in to unblock a user")
	if _config.offline_mode:
		return ApiResult.client_error("unprocessable", "unblocking requires a live server (SPEC §15).")
	return await _request(HTTPClient.METHOD_DELETE, "/moderation/blocks/%s" % user_id, {}, null, true)

# ===========================================================================
# Transport (network) — pure helpers below are unit-testable without a socket
# ===========================================================================

# Build a URL query string from a {key: value} dict. Booleans serialise to the
# literal "true"/"false" the server's BoolParam expects (SPEC §8); null / "" are
# skipped; values are percent-encoded. PURE — tested directly.
func build_query(query: Dictionary) -> String:
	var parts: Array[String] = []
	var keys := query.keys()
	keys.sort()  # deterministic ordering (stable fixtures/tests)
	for k in keys:
		var v = query[k]
		if v == null:
			continue
		var sv: String
		if v is bool:
			sv = "true" if v else "false"
		else:
			sv = str(v)
		if sv == "":
			continue
		parts.append("%s=%s" % [str(k).uri_encode(), sv.uri_encode()])
	return "&".join(parts)

func _request(method: int, path: String, query: Dictionary, body: Variant,
		require_auth: bool, send_auth_if_present: bool = true) -> ApiResult:
	_ensure_init()
	if require_auth and not is_signed_in():
		return ApiResult.client_error("unauthorized", "authentication required for %s" % path)
	var url := _config.url_for(path)
	var qs := build_query(query)
	if qs != "":
		url += "?" + qs
	var headers: Array[String] = ["Accept: application/json"]
	var body_str := ""
	if body != null:
		headers.append("Content-Type: application/json")
		body_str = JSON.stringify(body)
	if send_auth_if_present and is_signed_in():
		headers.append("Authorization: Bearer " + _session.access_token)

	var req := HTTPRequest.new()
	req.timeout = _config.timeout_seconds
	add_child(req)
	var err := req.request(url, PackedStringArray(headers), method, body_str)
	if err != OK:
		req.queue_free()
		return ApiResult.client_error("internal", "request dispatch failed (err=%d) for %s" % [err, url])
	var res = await req.request_completed
	req.queue_free()
	# res == [result:int, response_code:int, headers:PackedStringArray, body:PackedByteArray]
	var result_code: int = res[0]
	var status: int = res[1]
	var raw: PackedByteArray = res[3]
	if result_code != HTTPRequest.RESULT_SUCCESS:
		return ApiResult.failure(status, "internal", "transport failure (result=%d) for %s" % [result_code, url])
	return parse_response(status, raw.get_string_from_utf8())

# Parse an HTTP status + raw JSON body into an ApiResult. On a non-2xx it maps
# the standard error envelope { error: { code, message } } (common.ts). PURE —
# tested directly with crafted bodies.
func parse_response(status: int, text: String) -> ApiResult:
	var parsed = JSON.parse_string(text) if text.strip_edges() != "" else {}
	if status >= 200 and status < 300:
		if parsed is Dictionary:
			return ApiResult.success(status, parsed)
		var wrap := ApiResult.success(status, {})
		if parsed is Array:
			wrap.items_body = parsed
		return wrap
	# Error path.
	var code := "internal"
	var message := "request failed (%d)" % status
	if parsed is Dictionary and parsed.has("error") and parsed["error"] is Dictionary:
		var env: Dictionary = parsed["error"]
		code = str(env.get("code", code))
		message = str(env.get("message", message))
	return ApiResult.failure(status, code, message)

# ---------------------------------------------------------------------------
# Session persistence (user://)
# ---------------------------------------------------------------------------
func _apply_auth(result: AuthDTO.AuthResult) -> void:
	if result == null or result.session == null:
		return
	_session = result.session
	_user = result.user if result.user != null else AuthDTO.User.new()
	_save_session()
	session_changed.emit(is_signed_in())

func _clear_session() -> void:
	_session = AuthDTO.Session.new()
	_user = AuthDTO.User.new()
	if FileAccess.file_exists(SESSION_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SESSION_PATH))
	session_changed.emit(false)

func _save_session() -> void:
	var f := FileAccess.open(SESSION_PATH, FileAccess.WRITE)
	if f == null:
		push_warning("[Api] could not persist session")
		return
	f.store_string(JSON.stringify({
		"session": _session.to_dict(),
		"user": _user.to_dict(),
	}))
	f.close()

func _load_session() -> void:
	if not FileAccess.file_exists(SESSION_PATH):
		return
	var f := FileAccess.open(SESSION_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		_session = AuthDTO.Session.from_dict(DtoUtil.obj(parsed, "session"))
		_user = AuthDTO.User.from_dict(DtoUtil.obj(parsed, "user"))
