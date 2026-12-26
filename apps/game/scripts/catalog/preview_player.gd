# PreviewPlayer — streams + plays a song's short preview clip (SPEC §8 "preview";
# SPEC §13 audio-ownership: the clip is ALWAYS derived from the ARTIST'S directly
# uploaded master, never third-party streaming audio). Lives under the catalog UI;
# the catalog card's Preview control and the song-detail screen drive it.
#
# Seam design:
#   * `play(song_id, preview)` takes a `CatalogDTO.SongPreview`. A remote
#     (http/https) `preview_url` is downloaded and decoded to an AudioStream
#     (mp3 / ogg / wav chosen by content-type) and played on an internal
#     AudioStreamPlayer.
#   * A res://- or user://-bundled dev clip loads directly.
#   * A dev-only / non-streamable scheme (e.g. the OFFLINE/FIXTURE placeholder
#     "fixture://…") cannot be streamed without a live CDN, so it reports
#     `preview_unavailable` HONESTLY rather than faking audio (the reality gate).
#   * Tap-to-toggle: previewing the same song again stops it.
#
# Lazy-init (never relies on `_ready`, so it works both in the live tree and when
# a test drives it directly) — mirrors the Phase-3 service/autoload convention.
class_name PreviewPlayer
extends Node

signal preview_started(song_id: String)
signal preview_stopped(song_id: String)
signal preview_unavailable(song_id: String, reason: String)

var _player: AudioStreamPlayer = null
var _http: HTTPRequest = null
var _current_song_id: String = ""
var _playing: bool = false
# Guards the async download so a rapid re-tap can't interleave two plays.
var _request_token: int = 0

func _ensure() -> void:
	if _player != null:
		return
	_player = AudioStreamPlayer.new()
	_player.name = "PreviewStreamPlayer"
	_player.finished.connect(_on_finished)
	add_child(_player)

# --- state (read by the UI to highlight the active Preview control) ---------
func is_playing() -> bool:
	return _playing

func current_song_id() -> String:
	return _current_song_id

func is_previewing(song_id: String) -> bool:
	return _playing and _current_song_id == song_id

# --- controls ---------------------------------------------------------------

# Tap-to-toggle: previewing the same song again stops it; otherwise (re)starts.
func toggle(song_id: String, preview) -> void:
	if _playing and _current_song_id == song_id:
		stop()
		return
	await play(song_id, preview)

func stop() -> void:
	_request_token += 1  # cancel any in-flight download
	if _player != null:
		_player.stop()
	var was := _current_song_id
	var had := _playing or was != ""
	_playing = false
	_current_song_id = ""
	if had:
		preview_stopped.emit(was)

# Fetch/decode/play `preview` for `song_id`. Coroutine — always `await`.
func play(song_id: String, preview) -> void:
	stop()
	if preview == null:
		preview_unavailable.emit(song_id, "no_preview")
		return
	var url := str(preview.preview_url)
	if url == "":
		preview_unavailable.emit(song_id, "no_preview_url")
		return
	if url.begins_with("http://") or url.begins_with("https://"):
		await _download_and_play(song_id, url, str(preview.content_type))
		return
	if url.begins_with("res://") or url.begins_with("user://"):
		var local := _load_local(url)
		if local == null:
			preview_unavailable.emit(song_id, "load_failed")
			return
		_play_stream(song_id, local)
		return
	# Unknown / dev-only scheme (e.g. the FIXTURE placeholder): not streamable
	# without a live CDN. Report honestly — never fabricate playback.
	preview_unavailable.emit(song_id, "unstreamable_scheme")

# Play an already-decoded stream (shared by the local/remote paths; also the
# tree-level seam a test drives with a synthesized clip).
func play_stream(song_id: String, stream: AudioStream) -> void:
	if stream == null:
		preview_unavailable.emit(song_id, "no_stream")
		return
	_play_stream(song_id, stream)

# --- internals --------------------------------------------------------------
func _download_and_play(song_id: String, url: String, content_type: String) -> void:
	_ensure()
	if _http == null:
		_http = HTTPRequest.new()
		add_child(_http)
	var token := _request_token
	var err := _http.request(url)
	if err != OK:
		preview_unavailable.emit(song_id, "request_failed")
		return
	var res = await _http.request_completed
	# A newer request (or a stop) superseded this one — drop the stale result.
	if token != _request_token:
		return
	# res == [result:int, status:int, headers:PackedStringArray, body:PackedByteArray]
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS:
		preview_unavailable.emit(song_id, "transport_%d" % int(res[0]))
		return
	var status := int(res[1])
	if status < 200 or status >= 300:
		preview_unavailable.emit(song_id, "http_%d" % status)
		return
	var stream := stream_from_bytes(res[3], content_type)
	if stream == null:
		preview_unavailable.emit(song_id, "decode_failed")
		return
	_play_stream(song_id, stream)

func _play_stream(song_id: String, stream: AudioStream) -> void:
	_ensure()
	_player.stream = stream
	_current_song_id = song_id
	_playing = true
	_start_playback()
	preview_started.emit(song_id)

# Start the AudioStreamPlayer. Playback can only begin once the node is inside the
# scene tree; when the player was built before the catalog scene is mounted (or in
# a renderer-free test) we defer the actual `play()` to tree entry.
func _start_playback() -> void:
	if _player.is_inside_tree():
		_player.play()
	elif not _player.tree_entered.is_connected(_resume_on_tree):
		_player.tree_entered.connect(_resume_on_tree, CONNECT_ONE_SHOT)

func _resume_on_tree() -> void:
	if _playing and _player != null and _player.stream != null:
		_player.play()

func _on_finished() -> void:
	var was := _current_song_id
	_playing = false
	_current_song_id = ""
	preview_stopped.emit(was)

func _load_local(url: String) -> AudioStream:
	if not ResourceLoader.exists(url):
		return null
	var r = load(url)
	return r if r is AudioStream else null

# Codec selection from the server's content-type (PURE — unit-tested directly).
# Preview masters default to MP3 (audio/mpeg); ogg and wav are also accepted.
static func codec_for(content_type: String) -> String:
	var ct := str(content_type).to_lower()
	if ct.contains("ogg") or ct.contains("vorbis"):
		return "ogg"
	if ct.contains("wav") or ct.contains("x-wav"):
		return "wav"
	return "mp3"

# Decode preview bytes into the matching AudioStream by content-type. Returns null
# on empty/undecodable input (the caller reports `decode_failed`). PURE except for
# the stream objects it constructs — no tree needed.
static func stream_from_bytes(bytes, content_type) -> AudioStream:
	if bytes == null:
		return null
	if bytes is PackedByteArray and (bytes as PackedByteArray).is_empty():
		return null
	match codec_for(content_type):
		"ogg":
			return AudioStreamOggVorbis.load_from_buffer(bytes)
		"wav":
			var w := AudioStreamWAV.new()
			w.data = bytes
			return w
		_:
			var m := AudioStreamMP3.new()
			m.data = bytes
			return m
