# CalibrationMath — pure, renderer-free timing math for the calibration flow
# (SPEC §5, §23). This is deliberately a plain RefCounted with only static
# functions and NO engine/IO/audio dependencies so it can be unit-tested
# headlessly, independently of the audio engine and the scene.
#
# The one job here is: given a set of player taps and the beat grid they were
# tapping against (both in the SAME millisecond clock domain — the Conductor's
# audio-position clock, SPEC §5), compute a single robust latency figure.
#
# Sign convention (matches GameConfig.audio_latency_ms, SPEC §5):
#   delta = tap_ms - nearest_beat_ms
#   A POSITIVE average delta means the player's taps land AFTER the beat — i.e.
#   they are reacting late because the sound reaches their ears later than the
#   reported playback position (output / Bluetooth latency). That same positive
#   number is stored as `audio_latency_ms`, the amount the music clock is
#   advanced before judgment. A negative average means they tap early.
#
# Robustness: human taps are noisy and occasionally wild (a missed tap, a double
# tap, a tap during a loop wrap). We reject outliers with a median + MAD
# (median absolute deviation) filter rather than a plain mean, which a single
# bad sample could drag by tens of ms, then average the survivors.
class_name CalibrationMath
extends RefCounted

# Below this many usable samples the measurement is reported but flagged not ok
# (the UI should ask the player to tap more).
const MIN_SAMPLES := 4

# Default MAD multiplier for outlier rejection. ~2.5 * MAD ≈ keep the central
# bulk while dropping clearly errant taps.
const DEFAULT_MAD_K := 2.5

# Dispersion floor (ms). When most taps are near-identical the MAD collapses to
# zero; without a floor a lone wild tap would survive (0 * k = 0 rejects
# nothing). The floor keeps taps within a few ms of the median but still rejects
# clearly errant ones. Small enough not to over-reject honest human jitter.
const MAD_FLOOR_MS := 3.0

# Taps further than this from ANY beat are treated as stray (missed/double taps)
# and never contribute a delta. Half a beat at a slow tempo is generous; the MAD
# filter does the fine rejection. Kept wide so legitimate late/early taps count.
const MAX_ABS_DELTA_MS := 250.0

# --- Public API -------------------------------------------------------------

# Compute the robust latency offset (ms) from taps against an explicit list of
# beat times. `taps` and `beat_times` are both in the same ms clock domain.
# Returns a Dictionary:
#   ok           : bool  — enough usable samples to trust the result
#   offset_ms    : float — robust mean delta (the value to store as latency)
#   sample_count : int   — taps that matched a beat within MAX_ABS_DELTA_MS
#   used         : int   — samples kept after outlier rejection
#   rejected     : int   — samples dropped as outliers
#   stray        : int   — taps that matched no beat within MAX_ABS_DELTA_MS
#   median_ms    : float — median delta before rejection
#   mad_ms       : float — median absolute deviation of the deltas
#   stddev_ms    : float — standard deviation of the kept samples
#   deltas       : Array — the matched per-tap deltas (diagnostics)
static func compute_offset(taps: Array, beat_times: Array, mad_k := DEFAULT_MAD_K) -> Dictionary:
	var deltas: Array[float] = []
	var stray := 0
	if not beat_times.is_empty():
		for t in taps:
			var d := _signed_delta_to_list(float(t), beat_times)
			if absf(d) <= MAX_ABS_DELTA_MS:
				deltas.append(d)
			else:
				stray += 1
	return _robust_stats(deltas, stray, mad_k)

# Same as compute_offset but against a uniform beat grid (period + phase), which
# is what the metronome tap-test uses. `period_ms` is 60000 / BPM.
static func compute_offset_uniform(taps: Array, period_ms: float, phase_ms := 0.0, mad_k := DEFAULT_MAD_K) -> Dictionary:
	var deltas: Array[float] = []
	var stray := 0
	if period_ms > 0.0:
		for t in taps:
			var d := float(t) - nearest_beat_uniform(float(t), period_ms, phase_ms)
			if absf(d) <= MAX_ABS_DELTA_MS:
				deltas.append(d)
			else:
				stray += 1
	return _robust_stats(deltas, stray, mad_k)

# Nearest beat time on a uniform grid: the multiple of `period_ms` (offset by
# `phase_ms`) closest to `tap_ms`.
static func nearest_beat_uniform(tap_ms: float, period_ms: float, phase_ms := 0.0) -> float:
	if period_ms <= 0.0:
		return tap_ms
	var n := roundf((tap_ms - phase_ms) / period_ms)
	return n * period_ms + phase_ms

# Signed delta (tap - nearest beat) against an explicit beat list. Public for
# callers/tests that want a single sample's error.
static func signed_delta(tap_ms: float, beat_times: Array) -> float:
	if beat_times.is_empty():
		return 0.0
	return _signed_delta_to_list(tap_ms, beat_times)

# --- Internals --------------------------------------------------------------

static func _signed_delta_to_list(tap_ms: float, beat_times: Array) -> float:
	var best_beat := float(beat_times[0])
	var best_abs := absf(tap_ms - best_beat)
	for b in beat_times:
		var fb := float(b)
		var a := absf(tap_ms - fb)
		if a < best_abs:
			best_abs = a
			best_beat = fb
	return tap_ms - best_beat

static func _robust_stats(deltas: Array[float], stray: int, mad_k: float) -> Dictionary:
	var result := {
		"ok": false,
		"offset_ms": 0.0,
		"sample_count": deltas.size(),
		"used": 0,
		"rejected": 0,
		"stray": stray,
		"median_ms": 0.0,
		"mad_ms": 0.0,
		"stddev_ms": 0.0,
		"deltas": deltas.duplicate(),
	}
	if deltas.is_empty():
		return result

	var med := _median(deltas)
	result.median_ms = med

	var abs_dev: Array[float] = []
	for d in deltas:
		abs_dev.append(absf(d - med))
	var mad := _median(abs_dev)
	result.mad_ms = mad

	# Clip wings beyond mad_k dispersions, with a floor so a wild tap can't
	# slip through when the MAD collapses to zero on near-identical taps.
	var threshold := mad_k * maxf(mad, MAD_FLOOR_MS)
	var survivors: Array[float] = []
	for d in deltas:
		if absf(d - med) <= threshold:
			survivors.append(d)
	# Degenerate guard: never reject the whole set.
	if survivors.is_empty():
		survivors = deltas.duplicate()

	result.used = survivors.size()
	result.rejected = deltas.size() - survivors.size()
	result.offset_ms = _mean(survivors)
	result.stddev_ms = _stddev(survivors, result.offset_ms)
	result.ok = result.used >= MIN_SAMPLES
	return result

static func _median(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var v := values.duplicate()
	v.sort()
	var n := v.size()
	if n % 2 == 1:
		return float(v[n / 2])
	return (float(v[n / 2 - 1]) + float(v[n / 2])) * 0.5

static func _mean(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var sum := 0.0
	for v in values:
		sum += float(v)
	return sum / values.size()

static func _stddev(values: Array, mean_value: float) -> float:
	if values.size() < 2:
		return 0.0
	var acc := 0.0
	for v in values:
		var d := float(v) - mean_value
		acc += d * d
	return sqrt(acc / values.size())
