# preview_player_test.gd — the catalog PreviewPlayer seam (SPEC §8 preview, §13
# audio-ownership). Covers: codec selection + buffer decoding (pure), the honest
# "unstreamable dev scheme" / no-preview refusals (never fakes audio — the reality
# gate), and the real play → toggle-stop state machine driven with a synthesized
# master-derived clip under the headless (dummy) audio driver.
extends TestBase

func _preview(url: String, ct: String = "audio/mpeg"):
	return CatalogDTO.SongPreview.from_dict({"preview_url": url, "content_type": ct})

# --- pure helpers ----------------------------------------------------------
func test_codec_for_content_type() -> void:
	assert_eq(PreviewPlayer.codec_for("audio/mpeg"), "mp3")
	assert_eq(PreviewPlayer.codec_for("audio/mp3"), "mp3")
	assert_eq(PreviewPlayer.codec_for("audio/ogg"), "ogg")
	assert_eq(PreviewPlayer.codec_for("audio/vorbis"), "ogg")
	assert_eq(PreviewPlayer.codec_for("audio/wav"), "wav")
	assert_eq(PreviewPlayer.codec_for("audio/x-wav"), "wav")
	assert_eq(PreviewPlayer.codec_for(""), "mp3", "defaults to the preview master mp3")

func test_stream_from_bytes_empty_is_null() -> void:
	assert_null(PreviewPlayer.stream_from_bytes(PackedByteArray(), "audio/mpeg"))
	assert_null(PreviewPlayer.stream_from_bytes(null, "audio/mpeg"))

func test_stream_from_bytes_wav_builds_stream() -> void:
	var pcm := PackedByteArray()
	pcm.resize(1024)
	var s := PreviewPlayer.stream_from_bytes(pcm, "audio/wav")
	assert_true(s is AudioStreamWAV, "wav content-type decodes to an AudioStreamWAV")

# --- refusals (never fabricate audio) --------------------------------------
func test_fixture_scheme_is_unstreamable() -> void:
	var pp := PreviewPlayer.new()
	var seen := {"id": "", "reason": ""}
	pp.preview_unavailable.connect(func(id, reason):
		seen["id"] = id
		seen["reason"] = reason)
	await pp.play("song-x", _preview("fixture://preview/neon-pulse.mp3"))
	assert_false(pp.is_playing(), "a non-streamable dev scheme never 'plays'")
	assert_eq(seen["id"], "song-x")
	assert_eq(seen["reason"], "unstreamable_scheme", "reported honestly, not faked")
	pp.free()

func test_null_preview_refused() -> void:
	var pp := PreviewPlayer.new()
	var reason := {"v": ""}
	pp.preview_unavailable.connect(func(_id, r): reason["v"] = r)
	await pp.play("song-x", null)
	assert_false(pp.is_playing())
	assert_eq(reason["v"], "no_preview")
	pp.free()

func test_empty_url_refused() -> void:
	var pp := PreviewPlayer.new()
	var reason := {"v": ""}
	pp.preview_unavailable.connect(func(_id, r): reason["v"] = r)
	await pp.play("song-x", _preview(""))
	assert_false(pp.is_playing())
	assert_eq(reason["v"], "no_preview_url")
	pp.free()

# --- real play → toggle-stop (synthesized clip, under the dummy audio driver) --
func _silent_wav(frames: int = 4410) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 22050
	wav.stereo = false
	var data := PackedByteArray()
	data.resize(frames * 2)  # 16-bit mono silence
	wav.data = data
	return wav

func test_play_then_toggle_stop() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var pp := PreviewPlayer.new()
	root.add_child(pp)
	var events := {"started": "", "stopped": ""}
	pp.preview_started.connect(func(id): events["started"] = id)
	pp.preview_stopped.connect(func(id): events["stopped"] = id)

	pp.play_stream("song-a", _silent_wav())
	assert_true(pp.is_playing(), "a decoded clip plays")
	assert_eq(pp.current_song_id(), "song-a")
	assert_true(pp.is_previewing("song-a"))
	assert_eq(events["started"], "song-a", "preview_started fired")

	# Tapping Preview on the same song again stops it (toggle).
	await pp.toggle("song-a", null)
	assert_false(pp.is_playing(), "toggle stopped the active preview")
	assert_eq(pp.current_song_id(), "")
	assert_eq(events["stopped"], "song-a", "preview_stopped fired")

	root.remove_child(pp)
	pp.free()

func test_switching_songs_restarts() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var pp := PreviewPlayer.new()
	root.add_child(pp)
	pp.play_stream("song-a", _silent_wav())
	# A different song: play_stream swaps the active preview.
	pp.play_stream("song-b", _silent_wav())
	assert_true(pp.is_playing())
	assert_eq(pp.current_song_id(), "song-b", "previewing the new song")
	assert_false(pp.is_previewing("song-a"))
	root.remove_child(pp)
	pp.free()
