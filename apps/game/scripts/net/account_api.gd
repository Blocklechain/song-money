# AccountApi — the in-game client for the account-lifecycle & privacy API
# (SPEC §14, §15), i.e. services/api/src/modules/account. It is a small Node so
# it can host its own HTTPRequest, and it REUSES the public `Api` autoload surface
# (base_url / access_token / build_query / parse_response) rather than editing the
# net scaffold. Account actions move real account state, so — like purchase
# verification — they are REFUSED in OFFLINE/FIXTURE mode instead of being faked
# (SPEC §24: never a silent mock of production functionality).
#
# The pure helpers (body builders + response readers) are static and unit-tested
# without a socket (see scripts/settings/account_api_test.gd).
class_name AccountApi
extends Node

# ---------------------------------------------------------------------------
# Pure helpers (no await, no socket) — unit-tested directly
# ---------------------------------------------------------------------------

# Body for POST /account/deletion. `reason` is omitted when blank.
static func deletion_body(confirm_username: String, reason: String = "") -> Dictionary:
	var body := {"confirm_username": confirm_username}
	if reason.strip_edges() != "":
		body["reason"] = reason.strip_edges()
	return body

# Body for POST /account/terms from a list of {kind, version} dictionaries.
static func accept_terms_body(policies: Array) -> Dictionary:
	var acc: Array = []
	for p in policies:
		acc.append({"kind": str(p.get("kind", "")), "version": str(p.get("version", ""))})
	return {"acceptances": acc}

# Given a GET /account/terms response, the policy kinds NOT yet accepted at their
# current version (what the UI must re-prompt for). Empty => fully accepted.
static func outstanding_terms(terms_status: Dictionary) -> Array:
	var out: Array = []
	var policies = terms_status.get("policies", [])
	if policies is Array:
		for p in policies:
			if p is Dictionary and not bool(p.get("accepted", false)):
				out.append(str(p.get("kind", "")))
	return out

# The {kind, version} pairs to accept to satisfy every current policy.
static func current_policy_pairs(terms_status: Dictionary) -> Array:
	var pairs: Array = []
	var policies = terms_status.get("policies", [])
	if policies is Array:
		for p in policies:
			if p is Dictionary:
				pairs.append({"kind": str(p.get("kind", "")), "version": str(p.get("current_version", ""))})
	return pairs

# A usable download URL from a data-export dict, or "" if not downloadable.
static func export_download_url(export_dict: Dictionary) -> String:
	if str(export_dict.get("status", "")) != "ready":
		return ""
	var url = export_dict.get("download_url", null)
	return str(url) if url != null else ""

# Whether a deletion-request dict is in the cancellable grace window.
static func can_cancel_deletion(deletion_dict: Dictionary) -> bool:
	return str(deletion_dict.get("status", "")) == "grace_period"

# Human one-liner describing a deletion request's state for the settings screen.
static func deletion_summary(deletion_dict) -> String:
	if deletion_dict == null or not (deletion_dict is Dictionary) or deletion_dict.is_empty():
		return "No deletion scheduled."
	match str(deletion_dict.get("status", "")):
		"grace_period":
			return "Deletion scheduled for %s. You can still cancel." % str(deletion_dict.get("grace_until", "?"))
		"purged":
			return "This account has been deleted."
		"cancelled":
			return "Deletion was cancelled."
		_:
			return "Deletion in progress."

# ---------------------------------------------------------------------------
# Network methods (await). Refused offline (never a silent mock).
# ---------------------------------------------------------------------------

func get_terms() -> ApiResult:
	return await _send(HTTPClient.METHOD_GET, "/account/terms", null, true)

func accept_terms(policies: Array) -> ApiResult:
	return await _send(HTTPClient.METHOD_POST, "/account/terms", accept_terms_body(policies), true)

func get_consent() -> ApiResult:
	return await _send(HTTPClient.METHOD_GET, "/account/consent", null, true)

func set_consent(kind: String, granted: bool) -> ApiResult:
	return await _send(HTTPClient.METHOD_PUT, "/account/consent", {"consent_kind": kind, "granted": granted}, true)

func request_export() -> ApiResult:
	return await _send(HTTPClient.METHOD_POST, "/account/export", {}, true)

func list_exports() -> ApiResult:
	return await _send(HTTPClient.METHOD_GET, "/account/export", null, true)

func get_deletion() -> ApiResult:
	return await _send(HTTPClient.METHOD_GET, "/account/deletion", null, true)

func request_deletion(confirm_username: String, reason: String = "") -> ApiResult:
	return await _send(HTTPClient.METHOD_POST, "/account/deletion", deletion_body(confirm_username, reason), true)

func cancel_deletion() -> ApiResult:
	return await _send(HTTPClient.METHOD_DELETE, "/account/deletion", null, true)

# Shared transport: reuses Api's base URL, bearer and response parser. Honest
# refusal offline (account state cannot be simulated — mirrors validate_purchase).
func _send(method: int, path: String, body: Variant, require_auth: bool) -> ApiResult:
	if Api.is_offline():
		return ApiResult.client_error("offline", "account actions require a live connection; refused offline")
	if require_auth and not Api.is_signed_in():
		return ApiResult.client_error("unauthorized", "authentication required for %s" % path)

	var url := Api.base_url() + path
	var headers: Array[String] = ["Accept: application/json"]
	var body_str := ""
	if body != null:
		headers.append("Content-Type: application/json")
		body_str = JSON.stringify(body)
	if Api.is_signed_in():
		headers.append("Authorization: Bearer " + Api.access_token())

	var req := HTTPRequest.new()
	add_child(req)
	var err := req.request(url, PackedStringArray(headers), method, body_str)
	if err != OK:
		req.queue_free()
		return ApiResult.client_error("internal", "request dispatch failed (err=%d) for %s" % [err, url])
	var res = await req.request_completed
	req.queue_free()
	var result_code: int = res[0]
	var status: int = res[1]
	var raw: PackedByteArray = res[3]
	if result_code != HTTPRequest.RESULT_SUCCESS:
		return ApiResult.failure(status, "internal", "transport failure (result=%d)" % result_code)
	return Api.parse_response(status, raw.get_string_from_utf8())
