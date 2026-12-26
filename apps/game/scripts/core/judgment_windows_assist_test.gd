# Tests for the JudgmentWindows assist tiers (SPEC §9). Level 0 must be identical
# to defaults() so ranked play + every existing test is unchanged; higher tiers
# widen monotonically.
extends TestBase

func test_assist_zero_is_defaults() -> void:
	var d := JudgmentWindows.defaults()
	var a0 := JudgmentWindows.for_assist(0)
	assert_almost_eq(a0.perfect_ms, d.perfect_ms, 0.0001, "assist 0 perfect == default")
	assert_almost_eq(a0.great_ms, d.great_ms, 0.0001, "assist 0 great == default")
	assert_almost_eq(a0.good_ms, d.good_ms, 0.0001, "assist 0 good == default")
	assert_almost_eq(a0.miss_ms, d.miss_ms, 0.0001, "assist 0 miss == default")

func test_scaled_widens_every_threshold() -> void:
	var w := JudgmentWindows.defaults().scaled(2.0)
	assert_almost_eq(w.perfect_ms, 50.0, 0.0001)
	assert_almost_eq(w.great_ms, 110.0, 0.0001)
	assert_almost_eq(w.good_ms, 190.0, 0.0001)
	assert_almost_eq(w.miss_ms, 280.0, 0.0001)

func test_tiers_are_monotonically_more_forgiving() -> void:
	var prev := 0.0
	for lvl in range(JudgmentWindows.max_assist_level() + 1):
		var w := JudgmentWindows.for_assist(lvl)
		assert_true(w.good_ms >= prev, "tier %d widens good window" % lvl)
		prev = w.good_ms

func test_assist_level_is_clamped() -> void:
	# Out-of-range levels clamp rather than crash.
	var hi := JudgmentWindows.for_assist(999)
	var lo := JudgmentWindows.for_assist(-5)
	assert_almost_eq(hi.perfect_ms, JudgmentWindows.for_assist(JudgmentWindows.max_assist_level()).perfect_ms, 0.0001)
	assert_almost_eq(lo.perfect_ms, JudgmentWindows.for_assist(0).perfect_ms, 0.0001)

func test_assist_names() -> void:
	assert_eq(JudgmentWindows.assist_name(0), "Strict")
	assert_eq(JudgmentWindows.assist_name(1), "Normal")
	assert_eq(JudgmentWindows.assist_name(JudgmentWindows.max_assist_level()), "Beginner")

func test_easier_windows_judge_a_late_tap_better() -> void:
	# A tap 80ms off is a MISS at Strict (good=95? within good actually) — pick a
	# delta that is NONE at strict but GOOD once eased, proving leniency helps.
	var strict := JudgmentWindows.for_assist(0)
	var easy := JudgmentWindows.for_assist(3) # ×2.0 → good=190
	assert_eq(strict.judge(120.0), JudgmentWindows.Judgment.NONE, "120ms is outside strict good")
	assert_ne(easy.judge(120.0), JudgmentWindows.Judgment.NONE, "120ms lands within eased good")
