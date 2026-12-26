# Tests for AdaptiveDifficulty (SPEC §9 difficulty scaling): skill tracking,
# assist/difficulty recommendations, and the one-way in-song struggle director.
extends TestBase

func test_performance_rewards_accuracy_and_clear() -> void:
	# A clean full-combo S reads higher than a sloppy low-accuracy run.
	var strong := AdaptiveDifficulty.performance_of(98.0, true, "S")
	var weak := AdaptiveDifficulty.performance_of(40.0, false, "D")
	assert_true(strong > weak, "clean play should out-score sloppy play")
	assert_true(strong <= 1.0 and weak >= 0.0, "performance stays in [0,1]")

func test_skill_ewma_converges_up_and_down() -> void:
	# Repeated strong play raises skill; repeated weak play lowers it.
	var up := 0.5
	for i in range(12):
		up = AdaptiveDifficulty.updated_skill(up, 97.0, true, "S")
	assert_true(up > 0.85, "sustained strong play should push skill high (got %f)" % up)

	var down := 0.5
	for i in range(12):
		down = AdaptiveDifficulty.updated_skill(down, 30.0, false, "D")
	assert_true(down < 0.35, "sustained weak play should push skill low (got %f)" % down)

func test_recommend_assist_helps_strugglers() -> void:
	# Low skill → a clearly forgiving tier; a strong casual player → gentle Normal.
	assert_true(AdaptiveDifficulty.recommend_assist(0.2) >= 2, "strugglers get a forgiving tier")
	assert_true(AdaptiveDifficulty.recommend_assist(0.9) <= 1, "strong players stay near Normal")
	# Monotonic: lower skill never recommends LESS help.
	assert_true(AdaptiveDifficulty.recommend_assist(0.2) >= AdaptiveDifficulty.recommend_assist(0.6),
		"assist is monotonic in skill")

func test_recommend_difficulty_bands() -> void:
	assert_eq(AdaptiveDifficulty.recommend_difficulty(0.2), "easy")
	assert_eq(AdaptiveDifficulty.recommend_difficulty(0.6), "medium")
	assert_eq(AdaptiveDifficulty.recommend_difficulty(0.9), "hard")

func test_director_eases_on_sustained_struggle() -> void:
	var d := AdaptiveDifficulty.new_director()
	var eased := 0
	# Feed 40 straight misses: the director should ease, but at most MAX_BUMPS.
	for i in range(40):
		eased += d.observe(JudgmentWindows.Judgment.MISS)
	assert_eq(eased, AdaptiveDifficulty.Director.MAX_BUMPS, "capped easing on sustained struggle")
	assert_eq(d.bumps_applied(), AdaptiveDifficulty.Director.MAX_BUMPS, "bumps tracked")

func test_director_does_not_ease_when_playing_well() -> void:
	var d := AdaptiveDifficulty.new_director()
	var eased := 0
	for i in range(40):
		eased += d.observe(JudgmentWindows.Judgment.PERFECT)
	assert_eq(eased, 0, "never eases a player who is hitting notes")

func test_director_is_one_way_and_respects_cooldown() -> void:
	var d := AdaptiveDifficulty.new_director()
	# Prime a full window of misses → first bump.
	var first := 0
	for i in range(AdaptiveDifficulty.Director.WINDOW):
		first += d.observe(JudgmentWindows.Judgment.MISS)
	assert_eq(first, 1, "one bump after a full struggling window")
	# Immediately after, a few more misses must NOT bump again (cooldown).
	var immediate := 0
	for i in range(3):
		immediate += d.observe(JudgmentWindows.Judgment.MISS)
	assert_eq(immediate, 0, "cooldown prevents back-to-back easing")
