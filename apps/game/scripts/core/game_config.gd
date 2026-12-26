# GameConfig — the persisted, per-device player configuration (SPEC §5).
#
# This is the plain data Resource; CalibrationStore (autoload) owns reading and
# writing it to user:// and broadcasting changes. Keep this script free of IO so
# it stays trivially unit-testable.
#
# Fields the Conductor / gameplay consume:
#   audio_latency_ms : output-latency compensation. Positive = audio reaches the
#                      player's ears LATER than the reported playback position,
#                      so the music clock is advanced by this amount before
#                      judgment (SPEC §5 calibration).
#   visual_offset_ms : rendering/visual sync offset applied to note spawn/approach
#                      so what the player SEES lines up with what they HEAR.
#   note_speed       : scroll-speed multiplier (1.0 = default); purely cosmetic,
#                      never affects timing or score.
class_name GameConfig
extends Resource

@export var audio_latency_ms: float = 0.0
@export var visual_offset_ms: float = 0.0
@export var note_speed: float = 1.0

# Accessibility / low-power (SPEC §7) — reduced visualizer effects.
@export var reduced_effects: bool = false

const NOTE_SPEED_MIN := 0.5
const NOTE_SPEED_MAX := 4.0
const LATENCY_LIMIT_MS := 500.0

func clamp_values() -> void:
	note_speed = clampf(note_speed, NOTE_SPEED_MIN, NOTE_SPEED_MAX)
	audio_latency_ms = clampf(audio_latency_ms, -LATENCY_LIMIT_MS, LATENCY_LIMIT_MS)
	visual_offset_ms = clampf(visual_offset_ms, -LATENCY_LIMIT_MS, LATENCY_LIMIT_MS)

func to_dict() -> Dictionary:
	return {
		"audio_latency_ms": audio_latency_ms,
		"visual_offset_ms": visual_offset_ms,
		"note_speed": note_speed,
		"reduced_effects": reduced_effects,
	}

func apply_dict(data: Dictionary) -> void:
	audio_latency_ms = float(data.get("audio_latency_ms", audio_latency_ms))
	visual_offset_ms = float(data.get("visual_offset_ms", visual_offset_ms))
	note_speed = float(data.get("note_speed", note_speed))
	reduced_effects = bool(data.get("reduced_effects", reduced_effects))
	clamp_values()

static func from_dict(data: Dictionary) -> GameConfig:
	var cfg := GameConfig.new()
	cfg.apply_dict(data)
	return cfg
