# ManualClockSource — a deterministic clock source for headless tests (SPEC §23).
#
# Same duck-typed interface as AudioClockSource, but with no engine audio. A test
# injects it via Conductor.set_clock_source() and drives time explicitly with
# advance()/set_raw_seconds(), so the full Conductor transport (start/pause/
# resume/restart/seek) can be exercised without a renderer or an audio device.
class_name ManualClockSource
extends RefCounted

var _raw_s: float = 0.0
var _wall_s: float = 0.0
var _paused: bool = false
var _playing: bool = false
var length_s: float = 0.0

# Advance real (wall) time by `dt` seconds. While playing and not paused the
# audio position advances with it; while paused it freezes exactly as a real
# paused AudioStreamPlayer does, while wall time keeps moving.
func advance(dt: float) -> void:
	_wall_s += dt
	if _playing and not _paused:
		_raw_s += dt

# --- source interface (mirrors AudioClockSource) ---------------------------

func start_playback(from_seconds: float) -> void:
	_raw_s = from_seconds
	_playing = true
	_paused = false

func set_paused(p: bool) -> void:
	_paused = p

func seek(seconds: float) -> void:
	_raw_s = maxf(seconds, 0.0)

func stop_playback() -> void:
	_playing = false
	_paused = false

func raw_seconds() -> float:
	return _raw_s

func wall_seconds() -> float:
	return _wall_s

func stream_length_seconds() -> float:
	return length_s

func is_active() -> bool:
	return _playing and not _paused

# --- test helpers ----------------------------------------------------------

func set_raw_seconds(v: float) -> void:
	_raw_s = maxf(v, 0.0)

func set_wall_seconds(v: float) -> void:
	_wall_s = v
