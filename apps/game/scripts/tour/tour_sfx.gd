# TourSfx — procedural sound effects for the World Tour board (Phase E;
# docs/design/world-tour-meta.md §3.6). No audio assets: every blip is
# synthesized from math (a frequency-swept oscillator with an exponential decay
# envelope), matching the project's "art from math" approach elsewhere.
#
# Pure + deterministic: frames()/to_wav() need no audio device, so the synthesis
# is unit-testable headlessly. Actual playback (TourAudio) needs a device.
class_name TourSfx
extends RefCounted

const SAMPLE_RATE := 22050

# event → oscillator params. freq sweeps freq→freq_end over dur seconds.
const EVENTS := {
	"move":   {"freq": 440.0, "freq_end": 680.0,  "dur": 0.12, "wave": "square", "vol": 0.22},
	"land":   {"freq": 680.0, "freq_end": 900.0,  "dur": 0.10, "wave": "sine",   "vol": 0.28},
	"gig_win":{"freq": 523.0, "freq_end": 1046.0, "dur": 0.45, "wave": "saw",    "vol": 0.33},
	"chest":  {"freq": 784.0, "freq_end": 1568.0, "dur": 0.55, "wave": "sine",   "vol": 0.33},
	"travel": {"freq": 330.0, "freq_end": 990.0,  "dur": 0.40, "wave": "saw",    "vol": 0.30},
	"error":  {"freq": 220.0, "freq_end": 120.0,  "dur": 0.22, "wave": "square", "vol": 0.24},
	"tap":    {"freq": 880.0, "freq_end": 880.0,  "dur": 0.05, "wave": "sine",   "vol": 0.18},
}

static func has_event(name: String) -> bool:
	return EVENTS.has(name)

# Mono float samples in [-vol, vol], length = round(dur * sr), with a swept
# oscillator and an exponential decay so each effect ends near silence.
static func frames(params: Dictionary, sr: int = SAMPLE_RATE) -> PackedFloat32Array:
	var dur: float = maxf(0.001, float(params.get("dur", 0.1)))
	var f0: float = float(params.get("freq", 440.0))
	var f1: float = float(params.get("freq_end", f0))
	var vol: float = clampf(float(params.get("vol", 0.25)), 0.0, 1.0)
	var wave: String = String(params.get("wave", "sine"))
	var n: int = int(round(dur * float(sr)))
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	for i in range(n):
		var t := float(i) / float(n)        # 0..1 progress
		var freq: float = lerpf(f0, f1, t)
		phase += TAU * freq / float(sr)
		var s := _osc(wave, phase)
		var env := exp(-4.0 * t)            # fast exponential decay
		out[i] = s * env * vol
	return out

static func _osc(wave: String, phase: float) -> float:
	match wave:
		"square":
			return 1.0 if sin(phase) >= 0.0 else -1.0
		"saw":
			var p := fmod(phase, TAU) / TAU
			return 2.0 * p - 1.0
		_:
			return sin(phase)

# Build a playable 16-bit PCM mono stream from an event's params.
static func to_wav(params: Dictionary, sr: int = SAMPLE_RATE) -> AudioStreamWAV:
	var f := frames(params, sr)
	var bytes := PackedByteArray()
	bytes.resize(f.size() * 2)
	for i in range(f.size()):
		var v: int = clampi(int(round(f[i] * 32767.0)), -32768, 32767)
		if v < 0:
			v += 65536
		bytes[i * 2] = v & 0xFF
		bytes[i * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.stereo = false
	wav.mix_rate = sr
	wav.data = bytes
	return wav

static func wav_for(name: String, sr: int = SAMPLE_RATE) -> AudioStreamWAV:
	if not EVENTS.has(name):
		return null
	return to_wav(EVENTS[name], sr)
