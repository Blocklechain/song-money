# spectrum_source_test.gd — headless coverage for the visualizer's audio-analysis
# math (SPEC §7 inputs, §23 testable independently of rendering/audio). Only the
# PURE helpers are exercised here; the live AudioServer tap and the Control's
# _draw are a separate on-device/visual gate.
extends TestBase

func test_band_edges_count_and_order() -> void:
	var edges := SpectrumSource.band_edges(8, 40.0, 16000.0)
	assert_eq(edges.size(), 9, "band_count + 1 edges")
	for i in range(1, edges.size()):
		assert_true(edges[i] > edges[i - 1], "edges strictly increasing")
	assert_almost_eq(edges[0], 40.0, 0.001, "first edge = min_hz")
	assert_almost_eq(edges[edges.size() - 1], 16000.0, 0.5, "last edge = max_hz")

func test_band_edges_log_spaced() -> void:
	# Log spacing: the first band is far narrower (Hz) than the last.
	var edges := SpectrumSource.band_edges(10, 40.0, 16000.0)
	var first := edges[1] - edges[0]
	var last := edges[edges.size() - 1] - edges[edges.size() - 2]
	assert_true(last > first * 5.0, "high bands span many more Hz than low bands")

func test_band_edges_empty_for_nonpositive() -> void:
	assert_eq(SpectrumSource.band_edges(0, 40.0, 16000.0).size(), 0)

func test_magnitude_to_norm_bounds() -> void:
	assert_eq(SpectrumSource.magnitude_to_norm(0.0), 0.0, "silence -> 0")
	assert_eq(SpectrumSource.magnitude_to_norm(-1.0), 0.0, "negative guarded -> 0")
	# A huge magnitude saturates at 1.0 (clamped).
	assert_almost_eq(SpectrumSource.magnitude_to_norm(1000.0), 1.0, 0.0001, "loud -> clamp 1.0")
	# A mid magnitude lands strictly inside (0,1).
	var mid := SpectrumSource.magnitude_to_norm(0.05)
	assert_true(mid > 0.0 and mid < 1.0, "mid magnitude in (0,1)")

func test_magnitude_to_norm_monotonic() -> void:
	var a := SpectrumSource.magnitude_to_norm(0.01)
	var b := SpectrumSource.magnitude_to_norm(0.1)
	assert_true(b >= a, "louder magnitude never maps lower")

func test_smooth_attack_faster_than_release() -> void:
	# Rising toward target uses attack; here attack=0.6 moves most of the way.
	var up := SpectrumSource.smooth(0.0, 1.0, 0.6, 0.05)
	assert_almost_eq(up, 0.6, 0.0001, "attack blend")
	# Falling toward target uses the slower release.
	var down := SpectrumSource.smooth(1.0, 0.0, 0.6, 0.05)
	assert_almost_eq(down, 0.95, 0.0001, "release blend (slow fall)")
	assert_true((1.0 - down) < up, "falls slower than it rises")

func test_smooth_converges_and_bounded() -> void:
	var v := 0.0
	for _i in 200:
		v = SpectrumSource.smooth(v, 0.8, 0.6, 0.05)
	assert_almost_eq(v, 0.8, 0.001, "converges to target")
