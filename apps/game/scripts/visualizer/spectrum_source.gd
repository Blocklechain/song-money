# SpectrumSource — the shared audio-analysis input for the visualizer engine
# (SPEC §7 "shared audio-analysis inputs"). It taps an audio bus with an
# AudioEffectSpectrumAnalyzer and exposes per-band magnitudes plus bass/mid/
# treble/amplitude energies.
#
# IMPORTANT (SPEC §7): the spectrum analyzer is a passive tap — it reads the
# audio the Conductor is already playing and never alters it, so it cannot
# interfere with gameplay sync or input. The analyzer is added to the bus at
# runtime (idempotent), so this needs no project bus-layout change.
#
# The frequency-band math and the magnitude→height normalization are PURE static
# functions (band_edges / magnitude_to_norm / smooth) so they are unit-testable
# headless, independently of any live AudioServer or rendering (SPEC §23). The
# live sampling (attach/sample) is a thin wrapper over those.
class_name SpectrumSource
extends RefCounted

const MIN_HZ := 40.0
const MAX_HZ := 16000.0
# dB window mapped to 0..1. Below FLOOR_DB -> silence; at/above CEIL_DB -> full.
const FLOOR_DB := -62.0
const CEIL_DB := -14.0

# Energy band splits (Hz) for bass/mid/treble.
const BASS_HZ := Vector2(40.0, 250.0)
const MID_HZ := Vector2(250.0, 2000.0)
const TREBLE_HZ := Vector2(2000.0, 16000.0)

var _bus_index: int = 0
var _analyzer: AudioEffectSpectrumAnalyzerInstance = null

# Ensures an AudioEffectSpectrumAnalyzer exists on `bus_name` and caches its live
# instance. Safe to call repeatedly. Returns true when a live instance is held.
func attach(bus_name: String = "Master") -> bool:
	_bus_index = AudioServer.get_bus_index(bus_name)
	if _bus_index < 0:
		_bus_index = 0
	var effect_idx := _find_analyzer_effect(_bus_index)
	if effect_idx < 0:
		var fx := AudioEffectSpectrumAnalyzer.new()
		AudioServer.add_bus_effect(_bus_index, fx)
		effect_idx = AudioServer.get_bus_effect_count(_bus_index) - 1
	var inst := AudioServer.get_bus_effect_instance(_bus_index, effect_idx)
	_analyzer = inst as AudioEffectSpectrumAnalyzerInstance
	return _analyzer != null

func is_attached() -> bool:
	return _analyzer != null

# Samples `band_count` logarithmically-spaced bands, each normalized to 0..1.
# Returns zeros when not attached (e.g. headless with no audio) so callers never
# branch on availability.
func sample(band_count: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(band_count)
	if _analyzer == null or band_count <= 0:
		return out
	var edges := band_edges(band_count, MIN_HZ, MAX_HZ)
	for i in band_count:
		var mag := _analyzer.get_magnitude_for_frequency_range(
			edges[i], edges[i + 1],
			AudioEffectSpectrumAnalyzerInstance.MAGNITUDE_AVERAGE)
		out[i] = magnitude_to_norm((mag as Vector2).length())
	return out

# Bass/mid/treble/overall energies in 0..1 (SPEC §7 inputs).
func energies() -> Dictionary:
	if _analyzer == null:
		return {"bass": 0.0, "mid": 0.0, "treble": 0.0, "amplitude": 0.0}
	var bass := _range_norm(BASS_HZ)
	var mid := _range_norm(MID_HZ)
	var treble := _range_norm(TREBLE_HZ)
	return {
		"bass": bass,
		"mid": mid,
		"treble": treble,
		"amplitude": (bass + mid + treble) / 3.0,
	}

func _range_norm(hz: Vector2) -> float:
	var mag := _analyzer.get_magnitude_for_frequency_range(
		hz.x, hz.y, AudioEffectSpectrumAnalyzerInstance.MAGNITUDE_AVERAGE)
	return magnitude_to_norm((mag as Vector2).length())

func _find_analyzer_effect(bus_index: int) -> int:
	for i in AudioServer.get_bus_effect_count(bus_index):
		if AudioServer.get_bus_effect(bus_index, i) is AudioEffectSpectrumAnalyzer:
			return i
	return -1

# ===========================================================================
# PURE helpers — covered by the headless test (no AudioServer needed).
# ===========================================================================

# Logarithmically-spaced band edges, inclusive of both ends. Returns
# `band_count + 1` frequencies from `min_hz` to `max_hz`. Log spacing matches
# human pitch perception so low bands aren't crushed into one bin.
static func band_edges(band_count: int, min_hz: float, max_hz: float) -> PackedFloat32Array:
	var edges := PackedFloat32Array()
	if band_count <= 0:
		return edges
	var log_min := log(maxf(min_hz, 1.0))
	var log_max := log(maxf(max_hz, min_hz + 1.0))
	for i in band_count + 1:
		var t := float(i) / float(band_count)
		edges.append(exp(lerpf(log_min, log_max, t)))
	return edges

# Maps a linear spectrum magnitude to a 0..1 height using the dB window
# [FLOOR_DB, CEIL_DB]. Monotonic, clamped, silence -> 0.
static func magnitude_to_norm(linear_magnitude: float) -> float:
	if linear_magnitude <= 0.0:
		return 0.0
	var db := linear_to_db(linear_magnitude)
	return clampf((db - FLOOR_DB) / (CEIL_DB - FLOOR_DB), 0.0, 1.0)

# Asymmetric smoothing: bars jump up fast (attack) and fall slowly (release) for
# a musical feel. `attack`/`release` are per-call blend factors in 0..1.
static func smooth(previous: float, target: float, attack: float, release: float) -> float:
	var rate := attack if target > previous else release
	return previous + (target - previous) * clampf(rate, 0.0, 1.0)
