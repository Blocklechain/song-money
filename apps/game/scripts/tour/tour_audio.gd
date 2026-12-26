# TourAudio — plays the procedural board SFX (TourSfx) through a small pool of
# AudioStreamPlayers, and optionally a looping city music bed. Pre-synthesizes
# each effect once into a cache. A node (not an autoload) the board owns.
class_name TourAudio
extends Node

const VOICES := 4

var _cache: Dictionary = {}          # event name -> AudioStreamWAV
var _players: Array[AudioStreamPlayer] = []
var _next: int = 0
var _bed: AudioStreamPlayer = null

func _ready() -> void:
	for i in range(VOICES):
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_players.append(p)
	_bed = AudioStreamPlayer.new()
	_bed.bus = "Master"
	_bed.volume_db = -14.0
	add_child(_bed)

# Play a named effect (TourSfx.EVENTS). No-op for an unknown name.
func play(event: String) -> void:
	if not TourSfx.has_event(event):
		return
	if not _cache.has(event):
		_cache[event] = TourSfx.wav_for(event)
	var stream: AudioStreamWAV = _cache[event]
	if stream == null or _players.is_empty():
		return
	var p := _players[_next % _players.size()]
	_next += 1
	p.stream = stream
	p.play()

# Start a looping music bed from a resource path, if it exists. Silent + safe
# when the bed asset is absent (none ship yet — artist beds come later).
func play_bed(bed_path: String) -> void:
	if _bed == null or bed_path == "" or not ResourceLoader.exists(bed_path):
		return
	var stream = load(bed_path)
	if stream is AudioStream:
		if stream is AudioStreamWAV:
			stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		_bed.stream = stream
		_bed.play()

func stop_bed() -> void:
	if _bed != null:
		_bed.stop()
