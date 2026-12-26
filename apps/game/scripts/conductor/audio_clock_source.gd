# AudioClockSource — the production clock source for the Conductor (SPEC §5).
#
# Wraps an AudioStreamPlayer + AudioServer and exposes the two readings the
# ConductorClock needs: the compensated audio playback position (`raw_seconds`)
# and a monotonic wall clock (`wall_seconds`). This is the ONLY place that
# touches the engine audio APIs, which keeps ConductorClock pure and headless-
# testable (SPEC §23). A test substitutes ManualClockSource via
# Conductor.set_clock_source().
class_name AudioClockSource
extends RefCounted

var player: AudioStreamPlayer

func _init(p: AudioStreamPlayer) -> void:
	player = p

func start_playback(from_seconds: float) -> void:
	if player:
		player.play(from_seconds)

func set_paused(p: bool) -> void:
	if player:
		player.stream_paused = p

func seek(seconds: float) -> void:
	if player:
		player.seek(maxf(seconds, 0.0))

func stop_playback() -> void:
	if player:
		player.stop()

# The authoritative audio position (seconds), compensated for output latency.
# get_time_since_last_mix() interpolates between coarse mix-boundary updates of
# get_playback_position(); get_output_latency() accounts for buffer/DAC delay so
# the value reflects what the player actually HEARS (SPEC §5).
func raw_seconds() -> float:
	if player == null or player.stream == null:
		return 0.0
	var pos := player.get_playback_position()
	pos += AudioServer.get_time_since_last_mix()
	pos -= AudioServer.get_output_latency()
	return maxf(pos, 0.0)

# A monotonic high-resolution wall clock (seconds) — NOT frame delta; used only
# to interpolate smoothly between coarse audio-position updates (SPEC §5).
func wall_seconds() -> float:
	return float(Time.get_ticks_usec()) / 1_000_000.0

func stream_length_seconds() -> float:
	if player and player.stream:
		return player.stream.get_length()
	return 0.0

func is_active() -> bool:
	return player != null and player.playing
