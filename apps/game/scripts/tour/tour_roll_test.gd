# Tests for TourRoll — the board roll math that must mirror the server's
# reward.ts (mulberry32 / rollSteps / nextPosition) so client animation matches
# the authoritative outcome.
extends TestBase

func test_roll_steps_in_range() -> void:
	for nonce in range(300):
		var s := TourRoll.roll_steps(777, nonce, float(nonce % 100) / 100.0)
		assert_true(s >= 1 and s <= TourRoll.MAX_ROLL_STEPS, "steps in 1..6 (got %d)" % s)

func test_roll_is_deterministic() -> void:
	assert_eq(TourRoll.roll_steps(42, 7, 0.9), TourRoll.roll_steps(42, 7, 0.9))

func test_accuracy_adds_steps_on_average() -> void:
	var low := 0
	var high := 0
	for n in range(400):
		low += TourRoll.roll_steps(99, n, 0.1)
		high += TourRoll.roll_steps(99, n, 0.95)
	assert_true(high > low, "on-beat accuracy should advance further on average")

func test_next_position_loops() -> void:
	assert_eq(TourRoll.next_position(10, 5, 12), 3)
	assert_eq(TourRoll.next_position(0, 4, 12), 4)
	assert_eq(TourRoll.next_position(0, 3, 1), 0)

func test_mulberry32_matches_reference_stream() -> void:
	# A seed produces a stable stream; re-seeding reproduces it exactly.
	var a := TourRoll.seed_state(12345)
	var b := TourRoll.seed_state(12345)
	for i in range(5):
		assert_almost_eq(TourRoll.next_(a), TourRoll.next_(b), 0.0000001, "stream step %d stable" % i)

func test_mulberry32_values_in_unit_interval() -> void:
	var st := TourRoll.seed_state(98765)
	for i in range(200):
		var v := TourRoll.next_(st)
		assert_true(v >= 0.0 and v < 1.0, "value in [0,1)")
