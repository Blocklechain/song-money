# sample_test.gd — trivial smoke test proving the harness discovers, runs, and
# reports. Safe to delete once real suites exist.
extends TestBase

func test_harness_runs() -> void:
	assert_true(true, "harness should run this")
	assert_eq(2 + 2, 4)

func test_core_enums_present() -> void:
	# The shared contract mirrors load and expose their values.
	assert_true(NoteKind.is_valid("tap"))
	assert_true(Difficulty.is_valid("hard"))
	assert_eq(Chart.LANE_COUNT, 4)
