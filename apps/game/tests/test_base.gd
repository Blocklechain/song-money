# TestBase — tiny zero-dependency assertion harness (SPEC §23).
#
# Test scripts extend this and define methods named `test_*`. The runner
# (res://tests/run_tests.gd) instantiates a fresh copy per test method, calls the
# method, then reads `failures`. Any entry in `failures` fails that test. No GUT
# or external addon is required; gameplay timing/score logic is pure GDScript and
# testable without a renderer (SPEC §5, §23).
class_name TestBase
extends RefCounted

var failures: Array[String] = []
var assertions: int = 0

# Optional per-test lifecycle hooks (override in a test script).
func before_each() -> void:
	pass

func after_each() -> void:
	pass

func fail(message: String) -> void:
	failures.append(message)

func assert_true(condition: bool, message := "expected true") -> void:
	assertions += 1
	if not condition:
		fail(message)

func assert_false(condition: bool, message := "expected false") -> void:
	assert_true(not condition, message)

func assert_eq(actual, expected, message := "") -> void:
	assertions += 1
	if actual != expected:
		var m := message if message != "" else "expected %s == %s" % [str(expected), str(actual)]
		fail("%s (got %s, expected %s)" % [m, str(actual), str(expected)])

func assert_ne(actual, unexpected, message := "") -> void:
	assertions += 1
	if actual == unexpected:
		fail(message if message != "" else "expected value != %s" % str(unexpected))

func assert_null(value, message := "expected null") -> void:
	assert_true(value == null, message)

func assert_not_null(value, message := "expected non-null") -> void:
	assert_true(value != null, message)

func assert_almost_eq(actual: float, expected: float, tolerance := 0.001, message := "") -> void:
	assertions += 1
	if absf(actual - expected) > tolerance:
		var m := message if message != "" else "expected ~%f" % expected
		fail("%s (got %f, expected %f +/- %f)" % [m, actual, expected, tolerance])
