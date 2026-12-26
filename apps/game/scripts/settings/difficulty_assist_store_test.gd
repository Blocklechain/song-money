# Tests for the AccessibilityStore difficulty-assist preference + skill tracking
# (SPEC §9). In-memory only (fields set explicitly) so it never depends on a
# persisted user:// prefs file from a previous run.
extends TestBase

func _store() -> AccessibilityStore:
	return AccessibilityStore.new()

func test_adaptive_resolves_from_skill() -> void:
	var s := _store()
	s.set_assist_pref(AccessibilityStore.ASSIST_ADAPTIVE)
	s.skill = 0.2
	assert_eq(s.resolved_assist_level(), AdaptiveDifficulty.recommend_assist(0.2),
		"adaptive follows the skill-based recommendation")
	s.skill = 0.95
	assert_eq(s.resolved_assist_level(), AdaptiveDifficulty.recommend_assist(0.95))

func test_pinned_tier_overrides_adaptive() -> void:
	var s := _store()
	s.set_assist_pref("strict")
	assert_eq(s.resolved_assist_level(), 0, "strict pins assist 0 (ranked-equivalent feel)")
	s.set_assist_pref("beginner")
	assert_eq(s.resolved_assist_level(), 4, "beginner pins the most forgiving tier")

func test_invalid_pref_falls_back_to_adaptive() -> void:
	var s := _store()
	s.set_assist_pref("nonsense")
	assert_eq(s.assist_pref, AccessibilityStore.ASSIST_ADAPTIVE, "unknown pref → adaptive")

func test_record_attempt_moves_skill() -> void:
	var s := _store()
	s.skill = 0.5
	s.record_attempt(98.0, true, "S")
	assert_true(s.skill > 0.5, "a strong attempt raises skill")
	var high := s.skill
	s.record_attempt(20.0, false, "D")
	assert_true(s.skill < high, "a weak attempt lowers skill")

func test_recommended_difficulty_tracks_skill() -> void:
	var s := _store()
	s.skill = 0.2
	assert_eq(s.recommended_difficulty(), "easy")
	s.skill = 0.9
	assert_eq(s.recommended_difficulty(), "hard")
