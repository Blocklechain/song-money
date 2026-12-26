# progression_screens_test.gd — the Phase-5 progression UI (SPEC §2A/§3/§9/§23).
# Each screen BINDS a fixture response (the server-authoritative shape) with no
# network and no SceneTree, and we assert the view reflects the SERVER values
# (the client invents nothing). Also covers the results reward OVERLAY: it builds
# the mapped moments and respects reduced-effects accessibility (SPEC §7) by
# showing final values immediately instead of withholding them behind animation.
extends TestBase

const ProgressionScreen := preload("res://scenes/progression/progression.gd")
const AchievementsScreen := preload("res://scenes/progression/achievements.gd")
const ChallengesScreen := preload("res://scenes/progression/challenges.gd")
const RewardOverlay := preload("res://scenes/progression/reward_overlay.gd")
const RewardMoment := preload("res://scripts/progression/reward_moment.gd")

# --- Fixtures (the server response shapes) ---------------------------------
func _progression_fixture() -> ProgressionDTO.ProgressionResponse:
	return ProgressionDTO.ProgressionResponse.from_dict({
		"state": {
			"user_id": "u1", "xp": 14000, "level": 10, "rank": "pulse", "stars": 12,
			"totals": {
				"songs_played": 40, "distinct_songs": 12, "distinct_artists": 8,
				"ranked_submissions": 35, "full_combos": 9, "perfect_plays": 3,
				"s_grades": 4, "best_combo": 220,
			},
		},
		"xp_into_level": 500, "xp_for_level": 2311,
		"song_stars": [
			{"song_id": "neon_circuit", "difficulty": "hard", "stars": 3},
			{"song_id": "prism_drive", "difficulty": "medium", "stars": 2},
		],
	})

func _achievements_fixture() -> ProgressionDTO.AchievementsResponse:
	return ProgressionDTO.AchievementsResponse.from_dict({
		"unlocked_count": 2, "total_count": 4,
		"achievements": [
			{"code": "first", "title": "First Steps", "description": "Play your first song", "category": "milestone", "unlocked": true, "progress": 1, "target": 1},
			{"code": "fc", "title": "Combo Breaker", "description": "Full combo 10 songs", "category": "skill", "unlocked": false, "progress": 3, "target": 10},
			{"code": "disc", "title": "Explorer", "description": "Play 5 artists", "category": "discovery", "unlocked": true, "progress": 5, "target": 5},
			{"code": "lvl", "title": "Rising", "description": "Reach level 20", "category": "progression", "unlocked": false, "progress": 10, "target": 20},
		],
	})

func _challenges_fixture() -> ProgressionDTO.ChallengesResponse:
	return ProgressionDTO.ChallengesResponse.from_dict({
		"server_time": "2026-12-26T00:00:00Z",
		"daily": [
			{"challenge": {"id": "d1", "period": "daily", "kind": "play_songs", "title": "Warm Up", "description": "Play 3 songs", "target": 3, "reward_xp": 100}, "status": "active", "progress": 1, "target": 3},
		],
		"weekly": [
			{"challenge": {"id": "w1", "period": "weekly", "kind": "earn_stars", "title": "Star Hunter", "description": "Earn 25 stars", "target": 25, "reward_xp": 500}, "status": "completed", "progress": 25, "target": 25},
		],
	})

func _award_fixture() -> ProgressionDTO.ProgressionAwardResult:
	return ProgressionDTO.ProgressionAwardResult.from_dict({
		"submission_id": "sub1", "xp_awarded": 320,
		"xp_breakdown": {"base": 200, "full_combo_bonus": 60, "first_clear_bonus": 60, "total": 320},
		"leveled_up": true, "previous_level": 9, "new_level": 10,
		"rank_changed": true, "previous_rank": "rookie", "new_rank": "pulse",
		"stars_delta": 1, "chart_stars": 3,
		"state": {"xp": 14000, "level": 10, "rank": "pulse"},
	})

# --- Progression screen -----------------------------------------------------
func test_progression_screen_binds_server_values() -> void:
	var screen = ProgressionScreen.new()
	screen.bind(_progression_fixture())
	assert_eq(screen.displayed_rank(), "pulse", "shows the server rank (not computed)")
	assert_eq(screen.displayed_level(), 10)
	var bar: ProgressBar = screen.xp_bar()
	assert_not_null(bar, "xp bar built")
	assert_eq(int(bar.max_value), 2311, "xp span from server")
	assert_eq(int(bar.value), 500, "xp-into-level from server")
	screen.free()

func test_progression_screen_max_level_full_bar() -> void:
	var resp := ProgressionDTO.ProgressionResponse.from_dict({
		"state": {"xp": 9999999, "level": 100, "rank": "legend"},
		"xp_into_level": 0, "xp_for_level": 0,
	})
	var screen = ProgressionScreen.new()
	screen.bind(resp)
	var bar: ProgressBar = screen.xp_bar()
	assert_eq(bar.value, bar.max_value, "max level renders a full bar, not a divide-by-zero")
	screen.free()

# --- Achievements screen ----------------------------------------------------
func test_achievements_screen_binds_counts_and_rows() -> void:
	var screen = AchievementsScreen.new()
	screen.bind(_achievements_fixture(), true)
	assert_eq(screen.unlocked_count(), 2)
	assert_eq(screen.total_count(), 4)
	assert_eq(screen.row_count(), 4, "one row per achievement (unlocked + locked)")
	screen.free()

# --- Challenges screen ------------------------------------------------------
func test_challenges_screen_binds_daily_and_weekly() -> void:
	var screen = ChallengesScreen.new()
	screen.bind(_challenges_fixture(), false)
	assert_eq(screen.daily_count(), 1)
	assert_eq(screen.weekly_count(), 1)
	assert_true(screen.status_text().contains("2026-12-26"), "shows server time")
	screen.free()

# --- Results reward overlay -------------------------------------------------
func test_overlay_builds_one_card_per_moment() -> void:
	var overlay = RewardOverlay.new()
	overlay.set_settings(VisualizerSettings.new())   # defaults (animation on)
	overlay.build(_award_fixture())
	var moments: Array = overlay.moments()
	assert_true(moments.size() >= 4, "xp + stars + level + rank at least")
	assert_eq(overlay.cards().size(), moments.size(), "exactly one card per mapped moment")
	overlay.free()

func test_overlay_reduced_effects_shows_final_xp_immediately() -> void:
	# Accessibility (SPEC §7): with reduced effects the XP value is shown at its
	# FINAL amount after build() — the reward is never hidden behind a tween.
	var reduced := VisualizerSettings.new()
	reduced.reduced_effects = true
	var overlay = RewardOverlay.new()
	overlay.set_settings(reduced)
	overlay.build(_award_fixture())
	assert_eq(overlay.xp_label_text(), "+320", "final value shown immediately when reduced")
	overlay.free()

func test_overlay_default_defers_xp_to_animation() -> void:
	# With animation enabled (and no live tree in the test) the count-up starts at
	# +0; play() would animate it up — proving the two paths differ only in motion.
	var overlay = RewardOverlay.new()
	overlay.set_settings(VisualizerSettings.new())
	overlay.build(_award_fixture())
	assert_eq(overlay.xp_label_text(), "+0", "count-up starts at zero when animating")
	overlay.free()

func test_mount_returns_null_without_award() -> void:
	var parent := Node.new()
	var overlay = RewardOverlay.mount(parent, null)
	assert_null(overlay, "nothing to celebrate → no overlay mounted")
	var from_flagged = RewardOverlay.mount_from_submission(parent, {"outcome": "flagged"})
	assert_null(from_flagged, "a flagged submission carries no award")
	parent.free()

func test_mount_from_submission_parses_and_mounts() -> void:
	var parent := Node.new()
	var submission := {
		"outcome": "accepted",
		"progression_award": {
			"submission_id": "sub1", "xp_awarded": 200,
			"xp_breakdown": {"base": 200, "total": 200},
			"state": {"xp": 200, "level": 1, "rank": "rookie"},
		},
	}
	var overlay = RewardOverlay.mount_from_submission(parent, submission, VisualizerSettings.new())
	assert_not_null(overlay, "accepted award mounts an overlay")
	assert_eq(overlay.moments().size(), 1, "xp-only award → one moment")
	parent.free()
