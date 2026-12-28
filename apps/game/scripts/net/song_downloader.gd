# SongDownloader — streams a catalog song's chart(s) + audio from the asset origin
# into the local user://songs cache that GameScene._load_song reads.
#
# The catalog API (ApiClient/CatalogService) serves song METADATA; the large
# binary assets (per-difficulty chart JSON + the playable .ogg) stream from an
# asset ORIGIN — a CDN / object store (R2) in production, a static origin in dev
# (see services/assets-origin). The origin lays each song out by convention:
#
#     <asset_base>/songs/<song_id>/<difficulty>.json      (chart, validated)
#     <asset_base>/songs/<song_id>/audio.ogg              (playable audio)
#
# matching GameScene.song_cache_paths exactly, so a streamed song drops straight
# into the cache the gameplay loader already understands.
#
# Contract: HTTP GET only, charts validated by ChartLoader and audio by the Ogg
# loader BEFORE being accepted, fully idempotent (a cached song is a no-op), and
# it NEVER throws — a failure returns {ok=false} and the caller keeps the fixture.
# A partial download is cleaned up so a half-written song never masquerades as
# cached.
class_name SongDownloader
extends Node

# Emitted as each asset lands, for a lightweight "streaming…" UI.
signal progress(song_id: String, phase: String)   # phase: "chart:<diff>" | "audio" | "done"

const CACHE_DIR := "user://songs"

# Origin base (no trailing slash), e.g. https://assets.song.money or http://127.0.0.1:8788.
# Used in DIRECT mode (dev static origin / public bucket).
var asset_base: String = ""
# PRIVATE-R2 mode: a presign endpoint that trades a song id for short-lived signed
# GET URLs (so the bucket stays private). When set, it takes precedence over
# asset_base. `url_token` is sent as both Authorization: Bearer and apikey.
var url_endpoint: String = ""
var url_token: String = ""
var timeout_seconds: float = 30.0
# Cap an audio download so a bad origin can't fill the disk (base units: bytes).
var max_audio_bytes: int = 32 * 1024 * 1024

var _http: HTTPRequest

func _ready() -> void:
	_ensure_http()

func _ensure_http() -> void:
	if _http == null or not is_instance_valid(_http):
		_http = HTTPRequest.new()
		add_child(_http)
	_http.timeout = timeout_seconds
	_http.body_size_limit = max_audio_bytes
	_http.use_threads = true

func base_dir_for(song_id: String) -> String:
	return "%s/%s" % [CACHE_DIR, song_id]

# True when every requested difficulty's chart + the audio are already on disk.
func is_cached(song_id: String, difficulties: Array) -> bool:
	var base := base_dir_for(song_id)
	if not FileAccess.file_exists("%s/audio.ogg" % base):
		return false
	for d in difficulties:
		if not FileAccess.file_exists("%s/%s.json" % [base, str(d)]):
			return false
	return true

# Stream the given song (if not already cached). `difficulties` is an Array of
# difficulty strings to fetch charts for ("easy"/"medium"/"hard"). Returns
# { ok: bool, cached: bool, error: String }. Never throws.
func ensure(song_id: String, difficulties: Array) -> Dictionary:
	if song_id == "":
		return {"ok": false, "cached": false, "error": "empty song_id"}
	if asset_base == "" and url_endpoint == "":
		return {"ok": false, "cached": false, "error": "no asset source configured"}
	if is_cached(song_id, difficulties):
		return {"ok": true, "cached": true, "error": ""}
	_ensure_http()
	var base := base_dir_for(song_id)
	var err := DirAccess.make_dir_recursive_absolute(base)
	if err != OK and not DirAccess.dir_exists_absolute(base):
		return {"ok": false, "cached": false, "error": "cannot create cache dir"}

	# Resolve per-asset URLs: via the presign endpoint (private R2) or built
	# directly against asset_base (dev static origin / public bucket).
	var resolved: Dictionary = await _resolve_urls(song_id, difficulties)
	if not resolved.get("ok", false):
		_cleanup(base)
		return {"ok": false, "cached": false, "error": "resolve urls: %s" % resolved.get("error", "?")}
	var chart_urls: Dictionary = resolved.get("charts", {})

	# 1. Charts — fetch, VALIDATE, then write (never write an invalid chart).
	for d in difficulties:
		var diff := str(d)
		var url: String = chart_urls.get(diff, "")
		if url == "":
			_cleanup(base)
			return {"ok": false, "cached": false, "error": "no url for chart %s" % diff}
		var got := await _fetch(url)
		if not got.ok:
			_cleanup(base)
			return {"ok": false, "cached": false, "error": "chart %s: %s" % [diff, got.error]}
		var text: String = got.body.get_string_from_utf8()
		var parsed := ChartLoader.parse(text)
		if not parsed.ok:
			_cleanup(base)
			return {"ok": false, "cached": false, "error": "chart %s invalid: %s" % [diff, parsed.error]}
		if not _write_bytes("%s/%s.json" % [base, diff], got.body):
			_cleanup(base)
			return {"ok": false, "cached": false, "error": "write chart %s failed" % diff}
		progress.emit(song_id, "chart:%s" % diff)

	# 2. Audio — fetch, write, then VALIDATE it loads as Ogg Vorbis.
	var audio_url: String = resolved.get("audio", "")
	if audio_url == "":
		_cleanup(base)
		return {"ok": false, "cached": false, "error": "no url for audio"}
	var audio := await _fetch(audio_url)
	if not audio.ok:
		_cleanup(base)
		return {"ok": false, "cached": false, "error": "audio: %s" % audio.error}
	var audio_path := "%s/audio.ogg" % base
	if not _write_bytes(audio_path, audio.body):
		_cleanup(base)
		return {"ok": false, "cached": false, "error": "write audio failed"}
	if AudioStreamOggVorbis.load_from_file(audio_path) == null:
		_cleanup(base)
		return {"ok": false, "cached": false, "error": "audio not valid Ogg Vorbis"}

	progress.emit(song_id, "done")
	return {"ok": true, "cached": false, "error": ""}

# Resolve per-asset download URLs → { ok, charts: {diff: url}, audio: url, error }.
# Presign endpoint when configured (private R2), else direct against asset_base.
func _resolve_urls(song_id: String, difficulties: Array) -> Dictionary:
	if url_endpoint != "":
		return await _resolve_via_endpoint(song_id, difficulties)
	var charts := {}
	for d in difficulties:
		charts[str(d)] = "%s/songs/%s/%s.json" % [asset_base, song_id, str(d)]
	return {"ok": true, "charts": charts, "audio": "%s/songs/%s/audio.ogg" % [asset_base, song_id], "error": ""}

# POST {id, difficulties} to the presign endpoint; expect {charts:{diff:url}, audio:url}.
func _resolve_via_endpoint(song_id: String, difficulties: Array) -> Dictionary:
	var headers := ["Content-Type: application/json"]
	if url_token != "":
		headers.append("Authorization: Bearer %s" % url_token)
		headers.append("apikey: %s" % url_token)
	var body := JSON.stringify({"id": song_id, "difficulties": difficulties})
	var started := _http.request(url_endpoint, headers, HTTPClient.METHOD_POST, body)
	if started != OK:
		return {"ok": false, "error": "request start %d" % started}
	var res = await _http.request_completed
	if res[0] != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "error": "transport %d" % res[0]}
	if res[1] < 200 or res[1] >= 300:
		return {"ok": false, "error": "http %d" % res[1]}
	var data = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY or not data.get("ok", false):
		return {"ok": false, "error": "bad presign response"}
	var charts := {}
	var raw_charts = data.get("charts", {})
	if typeof(raw_charts) == TYPE_DICTIONARY:
		for k in raw_charts:
			charts[str(k)] = str(raw_charts[k])
	return {"ok": true, "charts": charts, "audio": str(data.get("audio", "")), "error": ""}

# One GET → { ok: bool, body: PackedByteArray, error: String }.
func _fetch(url: String) -> Dictionary:
	var started := _http.request(url)
	if started != OK:
		return {"ok": false, "body": PackedByteArray(), "error": "request start %d" % started}
	var res = await _http.request_completed
	# res = [result, response_code, headers, body]
	var result: int = res[0]
	var code: int = res[1]
	var body: PackedByteArray = res[3]
	if result != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "body": PackedByteArray(), "error": "transport %d" % result}
	if code < 200 or code >= 300:
		return {"ok": false, "body": PackedByteArray(), "error": "http %d" % code}
	if body.is_empty():
		return {"ok": false, "body": PackedByteArray(), "error": "empty body"}
	return {"ok": true, "body": body, "error": ""}

func _write_bytes(path: String, data: PackedByteArray) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(data)
	f.close()
	return true

# Remove a partially-written song dir so it never reads as cached.
func _cleanup(base: String) -> void:
	var dir := DirAccess.open(base)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not dir.current_is_dir():
			dir.remove(name)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(base)
