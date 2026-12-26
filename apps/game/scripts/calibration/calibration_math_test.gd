# calibration_math_test.gd — timing-calibration math + persistence round-trip
# (SPEC §5 calibration, §23 "timing calculations", testable without a renderer).
#
# Covers:
#   * CalibrationMath.nearest_beat_uniform / signed_delta
#   * offset computation from sampled taps (uniform grid + explicit beat list)
#   * outlier rejection (MAD) and stray-tap handling
#   * sign convention (late taps -> positive latency, early -> negative)
#   * values round-trip through the real CalibrationStore (user:// persistence)
#
# The CalibrationStore tests instantiate the autoload SCRIPT directly (autoloads
# are not mounted under the --script test runner) and back up / restore the real
# user://calibration.json so a dev's saved calibration is never clobbered.
extends TestBase

const STORE_SCRIPT := "res://scripts/core/calibration_store.gd"
const SAVE_PATH := "user://calibration.json"

var _backup_existed := false
var _backup_text := ""

func before_each() -> void:
	_backup_existed = FileAccess.file_exists(SAVE_PATH)
	if _backup_existed:
		_backup_text = FileAccess.get_file_as_string(SAVE_PATH)
	# Start each store test from a clean slate.
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))

func after_each() -> void:
	# Restore whatever the dev had (or remove the file we created).
	if _backup_existed:
		var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		if f != null:
			f.store_string(_backup_text)
			f.close()
	elif FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))

# --- Grid math --------------------------------------------------------------

func test_nearest_beat_uniform_rounds_to_closest() -> void:
	# 120 BPM -> 500 ms period.
	assert_almost_eq(CalibrationMath.nearest_beat_uniform(0.0, 500.0), 0.0)
	assert_almost_eq(CalibrationMath.nearest_beat_uniform(240.0, 500.0), 0.0)
	assert_almost_eq(CalibrationMath.nearest_beat_uniform(260.0, 500.0), 500.0)
	assert_almost_eq(CalibrationMath.nearest_beat_uniform(1490.0, 500.0), 1500.0)

func test_nearest_beat_uniform_handles_phase() -> void:
	# Grid shifted by a 30 ms leading-silence phase.
	assert_almost_eq(CalibrationMath.nearest_beat_uniform(31.0, 500.0, 30.0), 30.0)
	assert_almost_eq(CalibrationMath.nearest_beat_uniform(531.0, 500.0, 30.0), 530.0)

func test_signed_delta_picks_nearest_in_list() -> void:
	var beats := [0.0, 500.0, 1000.0, 1500.0]
	assert_almost_eq(CalibrationMath.signed_delta(520.0, beats), 20.0)
	assert_almost_eq(CalibrationMath.signed_delta(480.0, beats), -20.0)

# --- Offset from taps -------------------------------------------------------

func test_late_taps_yield_positive_latency() -> void:
	# Player taps a steady +40 ms late against every beat of a 120 BPM grid.
	var period := 500.0
	var taps: Array = []
	for i in range(12):
		taps.append(i * period + 40.0)
	var r := CalibrationMath.compute_offset_uniform(taps, period)
	assert_true(r.ok, "12 clean taps should be ok")
	assert_almost_eq(r.offset_ms, 40.0, 0.5)
	assert_eq(r.rejected, 0)
	assert_eq(r.stray, 0)

func test_early_taps_yield_negative_latency() -> void:
	var period := 500.0
	var taps: Array = []
	for i in range(12):
		taps.append(i * period - 25.0)
	var r := CalibrationMath.compute_offset_uniform(taps, period)
	assert_true(r.ok)
	assert_almost_eq(r.offset_ms, -25.0, 0.5)

func test_noisy_taps_average_out() -> void:
	# Jitter around a +30 ms bias; robust mean should land near +30.
	var period := 500.0
	var jitter := [8.0, -6.0, 3.0, -4.0, 5.0, -2.0, 7.0, -5.0, 1.0, -3.0]
	var taps: Array = []
	for i in range(jitter.size()):
		taps.append(i * period + 30.0 + float(jitter[i]))
	var r := CalibrationMath.compute_offset_uniform(taps, period)
	assert_true(r.ok)
	assert_almost_eq(r.offset_ms, 30.0, 5.0)

func test_single_wild_tap_is_rejected() -> void:
	# Eleven tight +20 ms taps and one errant one well inside MAX_ABS_DELTA.
	var period := 500.0
	var taps: Array = []
	for i in range(11):
		taps.append(i * period + 20.0)
	taps.append(11 * period + 180.0) # wild but still matches the 11th beat
	var r := CalibrationMath.compute_offset_uniform(taps, period)
	assert_eq(r.sample_count, 12, "all 12 matched a beat")
	assert_true(r.rejected >= 1, "the wild tap must be rejected")
	# Result must stay close to the honest +20 ms, not dragged toward the outlier.
	assert_almost_eq(r.offset_ms, 20.0, 2.0)

func test_stray_tap_past_last_beat_is_not_counted() -> void:
	# Strays only arise on a finite (explicit) beat list: a tap far from every
	# beat. On a uniform grid the nearest beat is always within half a period.
	var beats := [0.0, 500.0, 1000.0, 1500.0, 2000.0, 2500.0]
	var taps: Array = []
	for b in beats:
		taps.append(float(b) + 15.0)
	taps.append(5000.0) # ~2500 ms past the last beat -> stray
	var r := CalibrationMath.compute_offset(taps, beats)
	assert_eq(r.stray, 1, "the far tap matches no beat within the window")
	assert_eq(r.sample_count, 6)
	assert_almost_eq(r.offset_ms, 15.0, 1.0)

func test_explicit_beat_list_matches_uniform() -> void:
	var period := 500.0
	var beats := [0.0, 500.0, 1000.0, 1500.0, 2000.0, 2500.0]
	var taps: Array = []
	for b in beats:
		taps.append(float(b) + 12.0)
	var r := CalibrationMath.compute_offset(taps, beats)
	assert_true(r.ok)
	assert_almost_eq(r.offset_ms, 12.0, 0.5)

func test_too_few_samples_not_ok() -> void:
	var r := CalibrationMath.compute_offset_uniform([10.0, 510.0], 500.0)
	assert_false(r.ok, "two samples is below MIN_SAMPLES")

func test_empty_input_is_safe() -> void:
	var r := CalibrationMath.compute_offset_uniform([], 500.0)
	assert_false(r.ok)
	assert_eq(r.sample_count, 0)
	assert_almost_eq(r.offset_ms, 0.0)

# --- Round-trip through CalibrationStore (user:// persistence) --------------

func test_calibration_round_trips_through_store() -> void:
	# Write with one store instance (save_config, no broadcast) ...
	var writer = load(STORE_SCRIPT).new()
	writer.config = GameConfig.new()
	writer.config.audio_latency_ms = 37.0
	writer.config.visual_offset_ms = -18.0
	writer.config.note_speed = 1.5
	assert_true(writer.save_config(), "save_config should succeed")

	# ... and read it back with a fresh instance.
	var reader = load(STORE_SCRIPT).new()
	reader.load_config()
	assert_almost_eq(reader.audio_latency_ms(), 37.0)
	assert_almost_eq(reader.visual_offset_ms(), -18.0)
	assert_almost_eq(reader.note_speed(), 1.5)

	writer.free()
	reader.free()

func test_store_mutator_persists_measured_latency() -> void:
	# The calibration scene calls set_audio_latency_ms(measured); confirm it sticks.
	var taps: Array = []
	for i in range(8):
		taps.append(i * 500.0 + 22.0)
	var stats := CalibrationMath.compute_offset_uniform(taps, 500.0)
	var measured: float = stats.offset_ms
	var writer = load(STORE_SCRIPT).new()
	writer.config = GameConfig.new()
	writer.set_audio_latency_ms(measured)

	var reader = load(STORE_SCRIPT).new()
	reader.load_config()
	assert_almost_eq(reader.audio_latency_ms(), 22.0, 0.5)

	writer.free()
	reader.free()
