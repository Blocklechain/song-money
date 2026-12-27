# Dice rolls drive board movement (World Board §3): 2d6 → sum 2..12, deterministic
# offline, with doubles detection and gradual multiplier unlocks.
extends TestBase

func test_roll_is_deterministic() -> void:
	var a := DiceRoller.roll(1001, 7)
	var b := DiceRoller.roll(1001, 7)
	assert_eq(a.d1, b.d1)
	assert_eq(a.d2, b.d2)
	assert_eq(a.sum, b.sum)

func test_roll_ranges_and_doubles_flag() -> void:
	for n in range(256):
		var r := DiceRoller.roll(1001, n)
		assert_true(r.d1 >= 1 and r.d1 <= 6, "d1 in 1..6")
		assert_true(r.d2 >= 1 and r.d2 <= 6, "d2 in 1..6")
		assert_true(r.sum >= 2 and r.sum <= 12, "sum in 2..12")
		assert_eq(r.sum, r.d1 + r.d2)
		assert_eq(r.doubles, r.d1 == r.d2)

func test_doubles_occur_across_many_rolls() -> void:
	var found := false
	for n in range(256):
		if DiceRoller.roll(1001, n).doubles:
			found = true
			break
	assert_true(found, "doubles should occur across many rolls")

func test_charges_for() -> void:
	assert_eq(DiceRoller.charges_for(1), 1)
	assert_eq(DiceRoller.charges_for(5), 5)
	assert_eq(DiceRoller.charges_for(20), 20)
	assert_eq(DiceRoller.charges_for(99), 1, "unknown multiplier costs 1")

func test_can_roll() -> void:
	assert_true(DiceRoller.can_roll(5, 5))
	assert_false(DiceRoller.can_roll(4, 5))
	assert_true(DiceRoller.can_roll(1, 1))

func test_multipliers_unlock_gradually() -> void:
	assert_true(DiceRoller.unlocked_multipliers(1).has(1))
	assert_false(DiceRoller.unlocked_multipliers(1).has(2))
	assert_true(DiceRoller.unlocked_multipliers(7).has(5))
	assert_false(DiceRoller.unlocked_multipliers(7).has(10))
	assert_true(DiceRoller.unlocked_multipliers(20).has(20))
