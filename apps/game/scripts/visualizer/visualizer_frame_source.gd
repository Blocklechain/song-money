# VisualizerFrameSource — computes the shared VisualizerFrame ONCE per rendered
# frame from the single AudioEffectSpectrumAnalyzer tap (SPEC §7 "shared
# audio-analysis inputs, computed once"). The VisualizerHost owns one of these
# and hands the resulting frame to whichever mode is active, so no mode ever
# touches the AudioServer itself.
#
# It composes the Phase-2 `SpectrumSource` (bass/mid/treble/amplitude energies
# via a passive bus tap — it never alters the audio, so it cannot affect gameplay
# sync or input) and adds the two time-domain inputs the contract needs:
#   * beat      — a decaying pulse poked to 1.0 on a Conductor `beat` signal.
#   * transient — an onset/attack intensity derived from the amplitude RISE.
#
# The beat-decay and transient math are PURE static functions so they are
# unit-testable headless, independently of any live AudioServer (SPEC §23). With
# no audio (headless) the energies read zero and the frame rests at silence.
class_name VisualizerFrameSource
extends RefCounted

# How fast the beat pulse decays (per second). A beat spikes to 1.0 then falls.
const BEAT_DECAY_PER_SEC := 3.0
# Smoothing of the energies feeding the frame (attack fast, release slow).
const ENERGY_ATTACK := 0.5
const ENERGY_RELEASE := 0.12
# Transient sensitivity: how much an amplitude rise maps into 0..1 onset.
const TRANSIENT_GAIN := 4.0

var _source: SpectrumSource = SpectrumSource.new()
var _beat_pulse: float = 0.0
var _bass: float = 0.0
var _mid: float = 0.0
var _treble: float = 0.0
var _amp: float = 0.0
var _prev_amp: float = 0.0

func attach(bus_name: String = "Master") -> bool:
	return _source.attach(bus_name)

func is_attached() -> bool:
	return _source.is_attached()

# Poke the beat pulse to full (called on a Conductor `beat`). The pulse then
# decays over subsequent frames so visuals kick then settle.
func on_beat() -> void:
	_beat_pulse = 1.0

# Produce one frame of the shared drive for this render step. `delta` is used
# ONLY to decay the beat pulse (a visual envelope) — never for song timing;
# `t_ms` is the authoritative Conductor clock passed in by the host (SPEC §5).
func sample(delta: float, t_ms: int) -> VisualizerFrame:
	var e := _source.energies()
	# Smooth the energies (asymmetric: jump up, ease down) for a musical feel.
	_bass = SpectrumSource.smooth(_bass, e["bass"], ENERGY_ATTACK, ENERGY_RELEASE)
	_mid = SpectrumSource.smooth(_mid, e["mid"], ENERGY_ATTACK, ENERGY_RELEASE)
	_treble = SpectrumSource.smooth(_treble, e["treble"], ENERGY_ATTACK, ENERGY_RELEASE)
	var amp_now: float = e["amplitude"]
	var transient := transient_from(_prev_amp, amp_now)
	_prev_amp = amp_now
	_amp = SpectrumSource.smooth(_amp, amp_now, ENERGY_ATTACK, ENERGY_RELEASE)
	_beat_pulse = decay(_beat_pulse, delta, BEAT_DECAY_PER_SEC)
	return VisualizerFrame.make(_bass, _mid, _treble, _amp, _beat_pulse, transient, t_ms)

func reset() -> void:
	_beat_pulse = 0.0
	_bass = 0.0
	_mid = 0.0
	_treble = 0.0
	_amp = 0.0
	_prev_amp = 0.0

# ===========================================================================
# PURE helpers — covered headless (no AudioServer / renderer needed, SPEC §23).
# ===========================================================================

# Decay a 0..1 pulse by `rate` per second, floored at 0.
static func decay(pulse: float, delta: float, rate: float) -> float:
	return maxf(0.0, pulse - delta * rate)

# Map a positive rise in normalized amplitude to a 0..1 onset intensity. A fall
# (or no change) yields 0; a sharp jump saturates toward 1. Monotonic, clamped.
static func transient_from(prev_amp: float, amp: float) -> float:
	var rise := amp - prev_amp
	if rise <= 0.0:
		return 0.0
	return clampf(rise * TRANSIENT_GAIN, 0.0, 1.0)
