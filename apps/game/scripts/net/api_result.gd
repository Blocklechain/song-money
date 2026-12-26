# ApiResult — the uniform envelope every ApiClient call returns.
#
# `ok` is true for a 2xx. On failure, `code` carries the server's machine error
# code (mirror of common.ts ApiErrorCode — e.g. "unauthorized", "unprocessable",
# "conflict") and `message` a human string. `data` is the parsed JSON body
# (Dictionary) for callers to hand to a DTO `from_dict`. `source` records where
# the result came from so a UI can label a fixture-served response honestly.
class_name ApiResult
extends RefCounted

enum Source { NETWORK, FIXTURE, CLIENT }

var ok: bool = false
var status: int = 0            # HTTP status (0 == never reached the server)
var code: String = ""          # ApiErrorCode on failure, "" on success
var message: String = ""
var data: Dictionary = {}      # parsed JSON object body ({} when none)
var items_body: Array = []     # parsed JSON array body (rare; e.g. raw lists)
var source: int = Source.NETWORK

static func success(status: int, data: Dictionary, source := Source.NETWORK) -> ApiResult:
	var r := ApiResult.new()
	r.ok = true
	r.status = status
	r.data = data
	r.source = source
	return r

static func failure(status: int, code: String, message: String, source := Source.NETWORK) -> ApiResult:
	var r := ApiResult.new()
	r.ok = false
	r.status = status
	r.code = code
	r.message = message
	r.source = source
	return r

# A client-side failure that never reached the server (no network, offline guard).
static func client_error(code: String, message: String) -> ApiResult:
	return failure(0, code, message, Source.CLIENT)

func is_fixture() -> bool:
	return source == Source.FIXTURE

func describe() -> String:
	if ok:
		return "ApiResult ok status=%d source=%d" % [status, source]
	return "ApiResult FAIL status=%d code=%s msg=%s" % [status, code, message]
