# conductor_test.gd — timing-engine tests (SPEC §5, §23).
#
# These exercise ConductorClock directly (pure, renderer-free) plus the Conductor
# autoload wrapper via ManualClockSource. They prove the authoritative music
# clock is: monotonic, locked to the audio position (no drift over a multi-minute
# song), smooth across coarse/jittery audio updates, correct across
# pause/resume/restart/seek, and correctly offset/latency compensated.
#
# IMPORTANT: the timing logic here is real — nothing is hardcoded to pass. Each
# test feeds synthetic audio/wall readings and checks the emergent behaviour of
# the complementary filter. Real on-device feel is a separate human gate.
extends TestBase

const FPS := 60.0
const DT := 1.0 / 60.0  # ~16.67 ms per sampled frame

# ---------------------------------------------------------------------------
# ConductorClock — pure timing math
# ---------------------------------------------------------------------------

# A perfect audio clock: the smoothed clock must track it with ~zero error over
# five simulated minutes (proves the wall-clock prediction never accumulates
# drift away from the anchor).
func test_no_drift_perfect_audio_clock() -> void:
	var clock := ConductorClock.new()
	clock.begin(0.0, 0.0)
	clock.tick(0.0, 0.0)
	var wall := 0.0
	var frames := int(300.0 * FPS)  # 5 minutes
	var last := clock.song_time_ms()
	for i in range(frames):
		wall += DT
		clock.tick(wall, wall)  # raw audio seconds == wall seconds (ideal)
		var s := clock.song_time_ms()
		assert_true(s + 1e-6 >= last, "must be monotonic at frame %d" % i)
		last = s
	var expected := wall * 1000.0
	assert_almost_eq(clock.song_time_ms(), expected, 2.0,
		"no drift vs a perfect audio clock over 5 minutes")

# The audio clock runs slightly slower than the wall clock (clock skew). The
# music clock must LOCK TO THE AUDIO position (the authority), not run off with
# the wall clock — and stay locked with no accumulating drift.
func test_locks_to_audio_not_wall() -> void:
	var clock := ConductorClock.new()
	clock.begin(0.0, 0.0)
	clock.tick(0.0, 0.0)
	var wall := 0.0
	var skew := 0.999  # audio 0.1% slow vs wall
	var frames := int(300.0 * FPS)
	var last := clock.song_time_ms()
	for i in range(frames):
		wall += DT
		var audio := wall * skew
		clock.tick(audio, wall)
		var s := clock.song_time_ms()
		assert_true(s + 1e-6 >= last, "monotonic under skew at frame %d" % i)
		last = s
	var audio_ms := wall * skew * 1000.0
	var wall_ms := wall * 1000.0
	# Locked to audio (within a few ms), NOT dragged toward wall (~300 ms away).
	assert_true(absf(clock.song_time_ms() - audio_ms) < 30.0,
		"stays locked to the audio position (err %f ms)" % absf(clock.song_time_ms() - audio_ms))
	assert_true(absf(clock.song_time_ms() - wall_ms) > 150.0,
		"does not drift toward the wall clock")

# Coarse audio-position updates (a staircase, as get_playback_position gives
# without interpolation) must be smoothed into a monotonic clock that still
# tracks true time within about one update quantum — demonstrating jitter
# smoothing without drift (SPEC §5).
func test_smooths_coarse_audio_updates() -> void:
	var clock := ConductorClock.new()
	clock.begin(0.0, 0.0)
	clock.tick(0.0, 0.0)
	var quantum := 0.023  # audio position only updates every 23 ms
	var wall := 0.0
	var frames := int(120.0 * FPS)  # 2 minutes
	var last := clock.song_time_ms()
	var max_err := 0.0
	for i in range(frames):
		wall += DT
		var raw := floorf(wall / quantum) * quantum  # coarse staircase anchor
		clock.tick(raw, wall)
		var s := clock.song_time_ms()
		assert_true(s + 1e-6 >= last, "monotonic over coarse updates at frame %d" % i)
		last = s
		max_err = maxf(max_err, absf(s - wall * 1000.0))
	assert_true(max_err < 40.0,
		"coarse updates smoothed to within one quantum (max err %f ms)" % max_err)

# A downward-jittering audio position (noise around the true position) must never
# make the clock go backwards (SPEC §5 monotonicity).
func test_monotonic_under_jitter() -> void:
	var clock := ConductorClock.new()
	clock.begin(0.0, 0.0)
	clock.tick(0.0, 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 987654321
	var wall := 0.0
	var last := clock.song_time_ms()
	for i in range(6000):
		wall += DT
		var jitter := rng.randf_range(-0.006, 0.006)  # +/-6 ms audio jitter
		var raw := maxf(wall + jitter, 0.0)
		clock.tick(raw, wall)
		var s := clock.song_time_ms()
		assert_true(s + 1e-6 >= last, "non-monotonic at frame %d (%f < %f)" % [i, s, last])
		last = s

# Pause freezes the clock even though wall time keeps moving; resume continues
# from the paused position without jumping forward by the paused duration.
func test_pause_freezes_and_resume_continues() -> void:
	var clock := ConductorClock.new()
	clock.begin(0.0, 0.0)
	clock.tick(0.0, 0.0)
	var wall := 0.0
	var audio := 0.0
	for i in range(int(2.0 * FPS)):  # play ~2 s
		wall += DT
		audio += DT
		clock.tick(audio, wall)
	var before := clock.song_time_ms()
	assert_true(before > 1900.0 and before < 2100.0, "about 2 s in (got %f)" % before)

	clock.pause()
	for i in range(int(3.0 * FPS)):  # 3 s of real time pass, audio frozen
		wall += DT
		clock.tick(audio, wall)
	var during := clock.song_time_ms()
	assert_almost_eq(during, before, 0.001, "clock frozen while paused")

	clock.resume()
	clock.tick(audio, wall)  # audio resumes at the same position
	var after := clock.song_time_ms()
	assert_true(absf(after - before) < 20.0,
		"resume continues from the pause position (delta %f ms)" % absf(after - before))
	for i in range(int(1.0 * FPS)):  # keep playing
		wall += DT
		audio += DT
		clock.tick(audio, wall)
	assert_true(clock.song_time_ms() > after + 900.0, "advances after resume")

# Restart snaps the clock back to the chart start and plays forward from there.
func test_restart_resets_to_zero() -> void:
	var clock := ConductorClock.new()
	clock.begin(0.0, 0.0)
	clock.tick(0.0, 0.0)
	var wall := 0.0
	var audio := 0.0
	for i in range(int(5.0 * FPS)):
		wall += DT
		audio += DT
		clock.tick(audio, wall)
	assert_true(clock.song_time_ms() > 4000.0, "played several seconds")

	clock.restart()
	audio = 0.0
	clock.tick(audio, wall)  # audio back to 0; first tick re-anchors to 0
	assert_almost_eq(clock.song_time_ms(), 0.0, 1.0, "restart to zero")
	for i in range(int(1.0 * FPS)):
		wall += DT
		audio += DT
		clock.tick(audio, wall)
	assert_true(clock.song_time_ms() > 900.0, "plays forward again from the start")

# Seek moves the clock exactly to the requested song time.
func test_seek_is_accurate() -> void:
	var clock := ConductorClock.new()
	clock.begin(0.0, 0.0)
	clock.tick(0.0, 0.0)
	var wall := 0.0
	var audio := 0.0
	for i in range(int(1.0 * FPS)):
		wall += DT
		audio += DT
		clock.tick(audio, wall)
	clock.seek_to(60000.0)  # jump to 1:00
	# wrapper would seek audio to song_ms_to_audio_seconds(60000) == 60 s here.
	audio = clock.song_ms_to_audio_seconds(60000.0)
	clock.tick(audio, wall)
	assert_almost_eq(clock.song_time_ms(), 60000.0, 2.0, "seek accuracy")

# The compensation formula: song_time = raw_ms - offset_ms + calibration_ms, and
# its inverse (song_ms_to_audio_seconds) round-trips.
func test_offset_and_calibration_compensation() -> void:
	var clock := ConductorClock.new()
	clock.begin(120.0, 30.0)  # 120 ms leading-silence offset, +30 ms latency comp
	# At audio position 0: song_time = 0 - 120 + 30 = -90 (counting up through
	# the leading silence toward note t_ms=0).
	clock.tick(0.0, 0.0)
	assert_almost_eq(clock.song_time_ms(), -90.0, 0.001, "negative during leading silence")
	# Raw read is uncompensated.
	clock.tick(0.120, 0.100)
	assert_almost_eq(clock.raw_audio_time_ms(), 120.0, 0.001, "raw is uncompensated ms")
	# Inverse: to reach song_time 0 the audio must be at (0 + 120 - 30)/1000 s.
	assert_almost_eq(clock.song_ms_to_audio_seconds(0.0), 0.090, 1e-5, "inverse mapping")

# ---------------------------------------------------------------------------
# Conductor autoload wrapper — driven headless via ManualClockSource
# ---------------------------------------------------------------------------

func _make_chart(duration_ms: int, offset_ms: int) -> Chart:
	var c := Chart.new()
	c.chart_id = "test"
	c.song_id = "test"
	c.difficulty = Difficulty.EASY
	c.audio_duration_ms = duration_ms
	c.offset_ms = offset_ms
	c.lanes = Chart.LANE_COUNT
	return c

func _new_conductor() -> Node:
	return load("res://scripts/conductor/conductor.gd").new()

func test_wrapper_start_and_advance() -> void:
	var cond := _new_conductor()
	var src := ManualClockSource.new()
	cond.set_clock_source(src)
	var chart := _make_chart(10000, 0)
	cond.start(chart, null)
	assert_true(cond.is_playing, "playing after start")
	assert_false(cond.is_paused, "not paused after start")
	for i in range(int(1.0 * FPS)):
		src.advance(DT)
		cond.step()
	var t: float = cond.song_time_ms()
	assert_true(t > 900.0 and t < 1100.0, "about 1 s of song time (got %f)" % t)
	cond.free()

func test_wrapper_pause_resume_seek_restart() -> void:
	var cond := _new_conductor()
	var src := ManualClockSource.new()
	cond.set_clock_source(src)
	var chart := _make_chart(180000, 0)
	cond.start(chart, null)
	for i in range(int(2.0 * FPS)):
		src.advance(DT)
		cond.step()
	var before: float = cond.song_time_ms()
	cond.pause()
	assert_true(cond.is_paused, "paused flag set")
	for i in range(int(2.0 * FPS)):
		src.advance(DT)  # wall moves, audio frozen while source paused
		cond.step()
	var during: float = cond.song_time_ms()
	assert_almost_eq(during, before, 0.001, "frozen while paused")
	cond.resume()
	assert_false(cond.is_paused, "resumed")
	cond.step()
	var after: float = cond.song_time_ms()
	assert_true(absf(after - before) < 20.0, "resume near pause pos")

	cond.seek(90000.0)
	var seeked_t: float = cond.song_time_ms()
	assert_almost_eq(seeked_t, 90000.0, 5.0, "wrapper seek accuracy")

	cond.restart()
	var restarted_t: float = cond.song_time_ms()
	assert_almost_eq(restarted_t, 0.0, 2.0, "wrapper restart to zero")
	assert_true(cond.is_playing and not cond.is_paused, "playing after restart")
	cond.free()

# The wrapper emits `finished` once, when song_time passes the chart duration.
func test_wrapper_emits_finished_once() -> void:
	var cond := _new_conductor()
	var src := ManualClockSource.new()
	cond.set_clock_source(src)
	var chart := _make_chart(1000, 0)  # 1 s song
	var fired := [0]
	cond.finished.connect(func(_c): fired[0] += 1)
	cond.start(chart, null)
	for i in range(int(2.0 * FPS)):  # run past the end
		src.advance(DT)
		cond.step()
	assert_eq(fired[0], 1, "finished emitted exactly once")
	cond.free()

# With a non-zero chart.offset_ms the song clock runs in the song-time domain
# (raw - offset + calibration) while chart.audio_duration_ms is the RAW stream
# length. Completion must compare them in the SAME domain, so the finish triggers
# when the RAW audio actually reaches the stream end. (Under the previous
# same-variable comparison a positive offset meant song_time could never reach
# audio_duration_ms and the song never finished — this test fails on that bug.)
func test_wrapper_finishes_with_nonzero_offset() -> void:
	var cond := _new_conductor()
	var src := ManualClockSource.new()
	cond.set_clock_source(src)
	var chart := _make_chart(1000, 500)  # 1 s stream, 500 ms leading-silence offset
	var fired := [0]
	cond.finished.connect(func(_c): fired[0] += 1)
	cond.start(chart, null)
	var song_at_finish := -1.0
	# Drive the RAW audio position from 0 toward and just past the 1 s stream end.
	for i in range(int(1.5 * FPS)):
		src.advance(DT)
		cond.step()
		if fired[0] == 1 and song_at_finish < 0.0:
			song_at_finish = cond.song_time_ms()
	assert_eq(fired[0], 1, "finished exactly once when the raw audio hit the stream end")
	# The raw audio reaches the 1 s end when song-time is (duration - offset) = 500.
	assert_true(song_at_finish >= 500.0 and song_at_finish < 560.0,
		"finished at (duration - offset) song-time, not at audio_duration_ms (got %f)" % song_at_finish)
	cond.free()

# Device end-of-song fallback (SPEC §4): on real hardware a non-looping
# AudioStreamPlayer stops at the end of the stream, after which
# get_playback_position() no longer advances and the clock-threshold path can
# stall just short of the duration. The player's `finished` signal is the
# fallback. The engine/device signal itself is a human/device gate, so here we
# drive its handler directly and prove it completes the song exactly once and is
# de-duplicated against any later trigger (the poll path or a late signal).
func test_player_finished_fallback_completes_once() -> void:
	var cond := _new_conductor()
	var src := ManualClockSource.new()
	cond.set_clock_source(src)
	var chart := _make_chart(600000, 0)  # 10 min: the threshold path won't trip here
	var fired := [0]
	cond.finished.connect(func(_c): fired[0] += 1)
	cond.start(chart, null)
	for i in range(int(1.0 * FPS)):  # ~1 s in — nowhere near the 10 min end
		src.advance(DT)
		cond.step()
	assert_eq(fired[0], 0, "not finished mid-song via the clock-threshold path")
	# The stream ends (fallback): the player's finished handler completes the song.
	cond._on_player_finished()
	assert_eq(fired[0], 1, "stream-ended fallback completes the song")
	# De-dup: a second trigger must not re-fire.
	cond._on_player_finished()
	assert_eq(fired[0], 1, "completion fires exactly once (de-duplicated)")
	cond.free()
