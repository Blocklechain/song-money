# Conductor (autoload singleton) — the authoritative music clock (SPEC §5).
#
# This is the thin Node wrapper around ConductorClock (the pure, drift-free
# timing engine in conductor_clock.gd). The wrapper owns an AudioStreamPlayer and
# a clock source (AudioClockSource in production, ManualClockSource in tests),
# reads the real audio position each frame, feeds it to the clock, and surfaces
# the public API documented in ARCHITECTURE.md. All of the non-trivial timing
# math lives in ConductorClock so it can be unit-tested without a renderer or an
# audio device (SPEC §5, §23).
#
# CRITICAL (SPEC §5): frame time (`_process` delta) is NEVER the clock. The clock
# is the audio playback position (see AudioClockSource.raw_seconds) corrected by
# chart.offset_ms and CalibrationStore.audio_latency_ms, smoothed by a wall-clock
# complementary filter that cannot accumulate drift (see ConductorClock).
#
# No `class_name` (the autoload global `Conductor` would collide). Access it as
# `Conductor`. Do NOT change the public signatures/signals/semantics below
# without updating ARCHITECTURE.md — Judge, ScoreKeeper, note rendering, and the
# visualizer all consume this.
extends Node

# Emitted when playback actually starts (first audio mix for the chart).
signal started(chart: Chart)
# Emitted once at end of song.
signal finished(chart: Chart)
# Beat-grid tick (optional; drives pulse visuals).
signal beat(beat_index: int)
signal paused()
signal resumed()
signal seeked(song_time_ms: float)

# --- Public state (read-only to consumers) ---------------------------------
var is_playing: bool = false
var is_paused: bool = false
var chart: Chart = null

# --- internals -------------------------------------------------------------
var _clock: ConductorClock = ConductorClock.new()
var _source = null            # duck-typed: AudioClockSource / ManualClockSource
var _player: AudioStreamPlayer = null
var _bus: Node = null
var _finished_emitted: bool = false
# True once the real AudioStreamPlayer has been observed actually playing this
# attempt; gates the "player stopped" completion fallback so an un-started player
# (and the headless ManualClockSource, which never drives the player) can't be
# mistaken for a finished song.
var _playback_observed: bool = false

func _ready() -> void:
	_player = AudioStreamPlayer.new()
	_player.name = "ConductorPlayer"
	add_child(_player)
	# End-of-song fallback for real hardware (SPEC §4): a non-looping stream stops
	# the audio player at its end, after which get_playback_position() no longer
	# advances and the smoothed clock can stall just short of the duration. The
	# player's own `finished` signal catches that; it is de-duplicated against the
	# clock-threshold path in _emit_finished so completion fires exactly once.
	_player.finished.connect(_on_player_finished)
	if _source == null:
		_source = AudioClockSource.new(_player)
	_bus = get_node_or_null("/root/SignalBus")
	_clock.set_calibration_ms(_current_calibration_ms())
	# Keep the clock's latency compensation live if the player recalibrates.
	if _bus and _bus.has_signal("calibration_changed"):
		_bus.calibration_changed.connect(_on_calibration_changed)

func _process(_delta: float) -> void:
	# NOTE: `_delta` is deliberately unused as a time source (SPEC §5). It only
	# gates how often we SAMPLE the audio position; the clock itself is driven by
	# the audio position + a monotonic wall clock inside ConductorClock.
	if is_playing and not is_paused:
		_tick()

# ============================================================================
# REQUIRED PUBLIC API — contract for build agents (ARCHITECTURE.md § Conductor).
# ============================================================================

# Authoritative, offset- and latency-compensated song position (ms). Pure read;
# safe every frame and from timing tests.
func song_time_ms() -> float:
	return _clock.song_time_ms()

# Uncompensated raw audio playback position (ms) — diagnostics / calibration.
func raw_audio_time_ms() -> float:
	return _clock.raw_audio_time_ms()

# Begin playback of `chart` against `audio`. Resets the clock and anchors it to
# the audio position; emits `started` once the clock is primed.
func start(chart_arg: Chart, audio: AudioStream) -> void:
	chart = chart_arg
	_finished_emitted = false
	_playback_observed = false
	var offset := float(chart.offset_ms) if chart != null else 0.0
	if _player != null and audio != null:
		_player.stream = audio
	_clock.begin(offset, _current_calibration_ms())
	if _source != null:
		_source.start_playback(0.0)
	is_playing = true
	is_paused = false
	_tick()  # prime: anchor song_time to the real audio position immediately
	started.emit(chart)
	if _bus != null:
		_bus.song_started.emit(chart)

func pause() -> void:
	if not is_playing or is_paused:
		return
	_clock.pause()
	if _source != null:
		_source.set_paused(true)
	is_paused = true
	paused.emit()
	if _bus != null:
		_bus.song_paused.emit()

func resume() -> void:
	if not is_playing or not is_paused:
		return
	if _source != null:
		_source.set_paused(false)
	_clock.resume()
	is_paused = false
	resumed.emit()
	if _bus != null:
		_bus.song_resumed.emit()

# Restart the current chart from the beginning (SPEC §4 restart).
func restart() -> void:
	_finished_emitted = false
	_playback_observed = false
	_clock.restart()
	if _source != null:
		_source.start_playback(0.0)
	is_playing = true
	is_paused = false
	_tick()
	if _bus != null:
		_bus.song_restarted.emit()

# Seek the music clock (and audio) to `ms` (song-time domain).
func seek(ms: float) -> void:
	var audio_s := _clock.song_ms_to_audio_seconds(ms)
	_clock.seek_to(ms)
	if _source != null:
		_source.seek(maxf(audio_s, 0.0))
	_tick()
	seeked.emit(ms)
	if _bus != null:
		_bus.song_seeked.emit(ms)

# Stop playback and clear state.
func stop() -> void:
	_clock.stop()
	if _source != null:
		_source.stop_playback()
	is_playing = false
	is_paused = false
	_playback_observed = false

# ============================================================================
# Test seams (SPEC §23) — let a headless test drive/sample time without audio.
# ============================================================================

# Inject a deterministic clock source (ManualClockSource) before start().
func set_clock_source(source) -> void:
	_source = source

# The underlying pure clock, for direct timing assertions.
func clock() -> ConductorClock:
	return _clock

# Advance one step from the injected source (mirrors a `_process` frame) so a
# headless test can drive time without the scene tree / renderer.
func step() -> void:
	if is_playing and not is_paused:
		_tick()

# --- internals -------------------------------------------------------------

func _tick() -> void:
	if _source == null:
		return
	_clock.tick(_source.raw_seconds(), _source.wall_seconds())
	# Latch that the real player actually started this attempt, so the
	# player-stopped fallback below only trips after genuine playback. Under the
	# headless ManualClockSource the player is never played, so this stays false
	# and the fallback never fires — the clock-threshold path drives completion.
	if _player != null and _player.playing:
		_playback_observed = true
	_check_finished()

# Completion is detected two ways, de-duplicated so `finished` fires exactly once
# whichever trips first (SPEC §4):
#   1. the smoothed song clock reaches the end of the audio (converted into the
#      song-time domain so a non-zero chart.offset_ms finishes cleanly); and
#   2. (device) the real stream ends — caught by the player's `finished` signal
#      (_on_player_finished) or by observing the player stop after it was running.
func _check_finished() -> void:
	if _finished_emitted or chart == null or not is_playing or is_paused:
		return
	# (1) Clock reached the end. chart.audio_duration_ms is a RAW stream length;
	# compare it against the song clock in the SAME (song-time) domain.
	var end_song_ms := _clock.audio_ms_to_song_ms(float(chart.audio_duration_ms))
	if _clock.song_time_ms() >= end_song_ms:
		_emit_finished()
		return
	# (2) Device fallback: the player was running and has now stopped (the stream
	# ended). get_playback_position() stops advancing at that point, so path (1)
	# may never be reached on hardware; catch the stop here.
	if _playback_observed and _player != null and not _player.playing:
		_emit_finished()

# AudioStreamPlayer.finished fallback (non-looping stream reached its end). Only
# meaningful mid-attempt; a late signal after stop() (is_playing == false) is
# ignored. De-duplicated via _emit_finished.
func _on_player_finished() -> void:
	if not is_playing or is_paused:
		return
	_emit_finished()

# Fire the end-of-song `finished` signal exactly once per attempt.
func _emit_finished() -> void:
	if _finished_emitted:
		return
	_finished_emitted = true
	finished.emit(chart)
	if _bus != null:
		_bus.song_finished.emit(chart)

func _on_calibration_changed(config) -> void:
	if config != null:
		_clock.set_calibration_ms(float(config.audio_latency_ms))

func _current_calibration_ms() -> float:
	# Guard: absolute node paths are only valid while inside the scene tree. A
	# headless test can drive the Conductor (or call it via GameFlow) before it
	# is parented; there is simply no calibration to read in that case.
	if not is_inside_tree():
		return 0.0
	var cal := get_node_or_null("/root/CalibrationStore")
	if cal != null:
		return cal.audio_latency_ms()
	return 0.0
