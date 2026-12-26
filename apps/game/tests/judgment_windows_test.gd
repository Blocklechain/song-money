# judgment_windows_test.gd — the window->judgment mapping is pure and testable
# without a renderer (SPEC §5, §23: timing calculations).
extends TestBase

func test_default_windows_are_nested_ascending() -> void:
	var w := JudgmentWindows.defaults()
	assert_true(w.perfect_ms < w.great_ms)
	assert_true(w.great_ms < w.good_ms)
	assert_true(w.good_ms <= w.miss_ms)

func test_judge_classifies_symmetric_error() -> void:
	var w := JudgmentWindows.defaults()
	assert_eq(w.judge(0.0), JudgmentWindows.Judgment.PERFECT)
	assert_eq(w.judge(-w.perfect_ms), JudgmentWindows.Judgment.PERFECT)
	assert_eq(w.judge(w.perfect_ms + 1.0), JudgmentWindows.Judgment.GREAT)
	assert_eq(w.judge(w.great_ms + 1.0), JudgmentWindows.Judgment.GOOD)
	assert_eq(w.judge(w.good_ms + 1.0), JudgmentWindows.Judgment.NONE)

func test_game_config_roundtrips_and_clamps() -> void:
	var cfg := GameConfig.new()
	cfg.note_speed = 99.0
	cfg.audio_latency_ms = 60.0
	cfg.clamp_values()
	assert_true(cfg.note_speed <= GameConfig.NOTE_SPEED_MAX)
	var restored := GameConfig.from_dict(cfg.to_dict())
	assert_almost_eq(restored.audio_latency_ms, 60.0)
	assert_almost_eq(restored.note_speed, cfg.note_speed)
