# VisualizerPreviewDriver — a SYNTHETIC audio-frame generator for the settings
# previews (SPEC §7 "artists can preview visualizer + palette before publishing").
# Phase 5, palette-accessibility slice.
#
# In a settings screen there is no song playing, so the real VisualizerFrameSource
# (which taps the audio bus) would feed silence and the preview would sit still.
# This driver fabricates a lively-but-deterministic VisualizerFrame from the
# preview's own elapsed time so the artist/player sees the mode + palette react.
# It is NEVER used in gameplay — the gameplay host always drives from the real
# Conductor clock + spectrum tap (SPEC §5). All values stay in the frame's 0..1
# contract so a preview exercises the exact same render path as a live frame.
#
# `synth()` is a PURE static function (no tree / no audio) so it is unit-tested
# headless (SPEC §23).
class_name VisualizerPreviewDriver
extends RefCounted

# Beats-per-minute of the fake groove the preview pulses to.
const PREVIEW_BPM := 120.0

# Build one synthetic frame for preview time `t_ms`. Deterministic: the same time
# always yields the same frame. Bands breathe out of phase; `beat` pulses on the
# PREVIEW_BPM grid; `transient` spikes just after each beat.
static func synth(t_ms: int) -> VisualizerFrame:
	var t := float(t_ms) / 1000.0
	var beat_period := 60.0 / PREVIEW_BPM
	var phase := fposmod(t, beat_period) / beat_period   # 0..1 within a beat

	var bass := 0.35 + 0.45 * _osc(t, 0.5, 0.0)
	var mid := 0.30 + 0.40 * _osc(t, 0.9, 0.33)
	var treble := 0.25 + 0.40 * _osc(t, 1.7, 0.66)
	var amplitude := 0.30 + 0.50 * _osc(t, 0.7, 0.15)
	# A decaying pulse each beat (1.0 at the beat, easing to ~0 before the next).
	var beat := pow(maxf(0.0, 1.0 - phase * 1.4), 2.0)
	# A sharp onset right at the beat.
	var transient := pow(maxf(0.0, 1.0 - phase * 6.0), 2.0)

	return VisualizerFrame.make(bass, mid, treble, amplitude, beat, transient, t_ms)

# A 0..1 oscillator (sine mapped into [0,1]) at `hz` with a 0..1 phase offset.
static func _osc(t: float, hz: float, phase01: float) -> float:
	return 0.5 + 0.5 * sin(TAU * (t * hz + phase01))
