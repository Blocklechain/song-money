# VisualizerFrame — ONE frame of the shared audio-analysis drive every
# visualizer renders from (SPEC §7 inputs), the Godot mirror of
# `packages/contracts/src/visualizer-analysis.ts` VisualizerAudioFrame.
#
# This is THE audio-input contract: the host (VisualizerHost) computes exactly
# one of these per rendered frame from the single AudioEffectSpectrumAnalyzer tap
# and hands the SAME frame to whichever mode is active — so all ten modes are
# interchangeable and read identical inputs. A mode NEVER re-analyzes audio and
# never reads frame `delta` for timing (SPEC §5): `t_ms` is the authoritative
# Conductor song-time, so a dropped frame cannot desync visuals from music.
#
# All band energies + amplitude are normalized 0..1 (loudness-independent). `beat`
# is a decaying 0..1 pulse that spikes to 1 on a detected beat; `transient` is a
# 0..1 onset/attack intensity for sharp hits.
class_name VisualizerFrame
extends RefCounted

var bass: float = 0.0
var mid: float = 0.0
var treble: float = 0.0
var amplitude: float = 0.0
var beat: float = 0.0
var transient: float = 0.0
var t_ms: int = 0

# A rest frame (silence) — what the host feeds before audio / in headless runs,
# so a mode's render path is exercised deterministically without a live tap.
static func zero() -> VisualizerFrame:
	return VisualizerFrame.new()

# Build + clamp from the shared inputs. Keeping construction in one place lets a
# mode trust that every field is already in 0..1 (except t_ms).
static func make(bass_v: float, mid_v: float, treble_v: float, amp_v: float,
		beat_v: float, transient_v: float, t: int) -> VisualizerFrame:
	var f := VisualizerFrame.new()
	f.bass = clampf(bass_v, 0.0, 1.0)
	f.mid = clampf(mid_v, 0.0, 1.0)
	f.treble = clampf(treble_v, 0.0, 1.0)
	f.amplitude = clampf(amp_v, 0.0, 1.0)
	f.beat = clampf(beat_v, 0.0, 1.0)
	f.transient = clampf(transient_v, 0.0, 1.0)
	f.t_ms = t
	return f

static func from_dict(d: Dictionary) -> VisualizerFrame:
	return make(
		DtoUtil.f(d, "bass"), DtoUtil.f(d, "mid"), DtoUtil.f(d, "treble"),
		DtoUtil.f(d, "amplitude"), DtoUtil.f(d, "beat"), DtoUtil.f(d, "transient"),
		DtoUtil.i(d, "t_ms"))

func to_dict() -> Dictionary:
	return {
		"bass": bass, "mid": mid, "treble": treble,
		"amplitude": amplitude, "beat": beat, "transient": transient,
		"t_ms": t_ms,
	}

# Convenience energy lookup by band name (handy for data-driven modes).
func energy(band: String) -> float:
	match band:
		"bass": return bass
		"mid": return mid
		"treble": return treble
		_: return amplitude
