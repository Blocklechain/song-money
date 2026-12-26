# Tests for TourSfx — the procedural board SFX synthesis (Phase E). Playback
# needs a device; the synthesis is pure and verified here.
extends TestBase

func test_every_event_synthesizes() -> void:
	for name in TourSfx.EVENTS.keys():
		var f := TourSfx.frames(TourSfx.EVENTS[name])
		assert_true(f.size() > 0, "%s produces samples" % name)

func test_frame_count_matches_duration() -> void:
	var sr := 22050
	var f := TourSfx.frames({"freq": 440.0, "dur": 0.1, "vol": 0.3}, sr)
	assert_eq(f.size(), int(round(0.1 * sr)), "n = dur * sample_rate")

func test_samples_within_volume() -> void:
	var vol := 0.3
	var f := TourSfx.frames({"freq": 500.0, "dur": 0.2, "vol": vol, "wave": "square"})
	for s in f:
		assert_true(absf(s) <= vol + 0.0001, "no sample exceeds the volume ceiling")

func test_decay_envelope_ends_quiet() -> void:
	var f := TourSfx.frames({"freq": 500.0, "dur": 0.3, "vol": 0.5})
	assert_true(absf(f[f.size() - 1]) < 0.05, "the tail decays toward silence")
	# and it starts with energy
	var head_peak := 0.0
	for i in range(mini(64, f.size())):
		head_peak = maxf(head_peak, absf(f[i]))
	assert_true(head_peak > 0.1, "the attack has real amplitude")

func test_waveforms_differ() -> void:
	var sine := TourSfx.frames({"freq": 300.0, "dur": 0.05, "wave": "sine"})
	var square := TourSfx.frames({"freq": 300.0, "dur": 0.05, "wave": "square"})
	var diff := false
	for i in range(sine.size()):
		if absf(sine[i] - square[i]) > 0.01:
			diff = true; break
	assert_true(diff, "square and sine are not identical")

func test_to_wav_is_16bit_mono_pcm() -> void:
	var wav := TourSfx.to_wav({"freq": 440.0, "dur": 0.1, "vol": 0.3}, 22050)
	assert_eq(wav.format, AudioStreamWAV.FORMAT_16_BITS)
	assert_false(wav.stereo)
	assert_eq(wav.mix_rate, 22050)
	# 2 bytes per mono 16-bit sample
	assert_eq(wav.data.size(), int(round(0.1 * 22050)) * 2)

func test_wav_for_unknown_is_null() -> void:
	assert_null(TourSfx.wav_for("nope"))
	assert_not_null(TourSfx.wav_for("chest"))
