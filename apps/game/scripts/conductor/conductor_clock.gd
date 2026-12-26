# ConductorClock — the pure, renderer-free authoritative music clock (SPEC §5).
#
# This class holds ALL of the drift-free timing math for the Conductor. It is a
# plain RefCounted with NO engine audio/rendering dependency, so the timing
# engine is testable headless and completely independent of rendering
# (SPEC §5, §23). The `Conductor` autoload (conductor.gd) is a thin Node wrapper
# that feeds this class real audio readings each frame; tests feed it synthetic
# readings via `tick()`.
#
# ---------------------------------------------------------------------------
# WHY THIS IS DRIFT-FREE (and why frame delta is NOT the source of truth):
#
# The AUTHORITATIVE signal is the audio playback position (`raw_seconds`), which
# in production is:
#     AudioStreamPlayer.get_playback_position()
#       + AudioServer.get_time_since_last_mix()
#       - AudioServer.get_output_latency()
# That value cannot drift away from the music because it IS the music's position.
# Its weakness is that `get_playback_position()` updates only at coarse audio-mix
# boundaries, so read naively it is steppy / jittery.
#
# To get a smooth, strictly-forward clock WITHOUT accumulating drift, we run a
# complementary filter (a software PLL):
#
#     predicted = song_ms + wall_dt         # advance by real elapsed wall time
#     song_ms   = predicted + a*(target - predicted)   # pull toward the anchor
#
# `wall_dt` comes from a monotonic OS clock (Time.get_ticks_usec in production) —
# it is NOT `_process` delta used as the clock; it only interpolates between the
# coarse audio updates. The per-tick pull toward `target` (the audio anchor)
# means the clock can never drift away from the audio: any lead/lag is corrected
# every tick, so error stays bounded for the whole song instead of accumulating.
# A small alpha keeps motion wall-dominated (smooth + monotonic between audio
# updates) while still locking to the audio position.
# ---------------------------------------------------------------------------
class_name ConductorClock
extends RefCounted

# Complementary-filter blend toward the audio anchor. Small => wall-clock
# dominated between coarse audio updates (smooth + monotonic); still fully
# locked to the audio position over time (no drift).
const DEFAULT_SMOOTH_ALPHA := 0.08

var smooth_alpha: float = DEFAULT_SMOOTH_ALPHA

# --- state -----------------------------------------------------------------
var _song_ms: float = 0.0          # smoothed authoritative song time (ms)
var _raw_ms: float = 0.0           # last raw audio position (ms, uncompensated)
var _offset_ms: float = 0.0        # chart.offset_ms (leading silence / sync)
var _calibration_ms: float = 0.0   # CalibrationStore.audio_latency_ms()

var _playing: bool = false
var _paused: bool = false
var _has_wall: bool = false        # have we seen a wall sample to diff against?
var _last_wall_s: float = 0.0
var _resync: bool = false          # next tick snaps smoothed time to the anchor

# --- configuration ---------------------------------------------------------

func configure(offset_ms: float, calibration_ms: float) -> void:
	_offset_ms = offset_ms
	_calibration_ms = calibration_ms

# Calibration can change mid-song (player opens calibration / settings). Offset
# is a fixed chart property, so only latency is live-updatable.
func set_calibration_ms(calibration_ms: float) -> void:
	_calibration_ms = calibration_ms

# --- transport -------------------------------------------------------------

# Begin a fresh attempt from the top of the chart. The first tick after this
# re-anchors the smoothed clock to the real audio position (which, at audio
# position 0, is `-offset + calibration` — the clock counts up through any
# leading silence and reaches 0 exactly when note t_ms=0 should be hit).
func begin(offset_ms: float, calibration_ms: float) -> void:
	_offset_ms = offset_ms
	_calibration_ms = calibration_ms
	_song_ms = 0.0
	_raw_ms = 0.0
	_playing = true
	_paused = false
	_has_wall = false
	_resync = true

func stop() -> void:
	_playing = false
	_paused = false
	_has_wall = false

func pause() -> void:
	if _playing:
		_paused = true

func resume() -> void:
	if _playing and _paused:
		_paused = false
		# Do not absorb the wall time that elapsed while paused, and re-anchor to
		# the (unchanged) audio position so resume starts exactly where we paused.
		_has_wall = false
		_resync = true

func restart() -> void:
	_song_ms = 0.0
	_raw_ms = 0.0
	_playing = true
	_paused = false
	_has_wall = false
	_resync = true

# Move the clock to `song_ms` (song-time domain). The wrapper also seeks the
# audio to the matching position (see song_ms_to_audio_seconds). The next tick
# snaps the smoother to the anchor so the seek is exact.
func seek_to(song_ms: float) -> void:
	_song_ms = song_ms
	_has_wall = false
	_resync = true

# Inverse of the compensation formula: the raw audio seconds the player must be
# at so that song_time == `song_ms`. Used by the wrapper to seek the audio.
func song_ms_to_audio_seconds(song_ms: float) -> float:
	return (song_ms + _offset_ms - _calibration_ms) / 1000.0

# The song-time (ms) that corresponds to a RAW audio position of `audio_ms` under
# the current compensation (song_time = raw - offset + calibration). Lets the
# wrapper compare the song clock against the raw stream length (chart.audio_
# duration_ms) in the correct domain, so a non-zero chart.offset_ms still finishes
# cleanly instead of over/undershooting by the offset.
func audio_ms_to_song_ms(audio_ms: float) -> float:
	return audio_ms - _offset_ms + _calibration_ms

# --- the core update -------------------------------------------------------

# Advance the clock. `raw_seconds` is the compensated audio playback position
# (seconds); `wall_seconds` is a monotonic wall clock (seconds). Both are
# injected so this is deterministic and renderer-free in tests.
func tick(raw_seconds: float, wall_seconds: float) -> void:
	_raw_ms = raw_seconds * 1000.0
	if not _playing or _paused:
		# Freeze song time; keep the wall baseline current so resume/unpause does
		# not jump by the elapsed-while-stopped wall duration.
		_last_wall_s = wall_seconds
		_has_wall = true
		return
	var target_ms := _raw_ms - _offset_ms + _calibration_ms
	if _resync or not _has_wall:
		_song_ms = target_ms
		_resync = false
		_has_wall = true
		_last_wall_s = wall_seconds
		return
	var wall_dt_ms := (wall_seconds - _last_wall_s) * 1000.0
	_last_wall_s = wall_seconds
	if wall_dt_ms < 0.0:
		wall_dt_ms = 0.0
	var predicted := _song_ms + wall_dt_ms
	_song_ms = predicted + smooth_alpha * (target_ms - predicted)

# --- pure reads (safe every frame and from tests) --------------------------

func song_time_ms() -> float:
	return _song_ms

func raw_audio_time_ms() -> float:
	return _raw_ms

func is_playing() -> bool:
	return _playing

func is_paused() -> bool:
	return _paused
