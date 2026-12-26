# phase5_flow_test.gd — the Phase-5 GameFlow nav additions (SPEC §9/§21/§23):
# the appended PROGRESSION / ACHIEVEMENTS / CHALLENGES screen states + views. Like
# the Phase-3/4 flow tests, a fresh GameFlow instance is used so the live autoload
# is not mutated, and scene swapping stays off (tests never arm navigation).
extends TestBase

const GameFlowScript := preload("res://scripts/flow/game_flow.gd")

func _make_flow():
	return GameFlowScript.new()

func test_progression_states_appended_preserving_order() -> void:
	var flow = _make_flow()
	# Every pre-existing value must be byte-identical (other code depends on them).
	assert_eq(flow.State.PLAYING, 7, "PLAYING unchanged")
	assert_eq(flow.State.RESULTS, 8, "RESULTS unchanged")
	assert_eq(flow.State.LEADERBOARD, 12, "Phase-4 LEADERBOARD unchanged")
	assert_eq(flow.State.PLAYER_PROFILE, 13, "Phase-4 PLAYER_PROFILE unchanged")
	# New Phase-5 states appended at the very end.
	assert_eq(flow.State.PROGRESSION, 14)
	assert_eq(flow.State.ACHIEVEMENTS, 15)
	assert_eq(flow.State.CHALLENGES, 16)
	flow.free()

func test_to_state_progression_emits_without_nav() -> void:
	var flow = _make_flow()
	var seen := {"to": -1}
	flow.state_changed.connect(func(_f, t): seen["to"] = t)
	flow.to_state(flow.State.PROGRESSION)
	assert_eq(flow.state, flow.State.PROGRESSION)
	assert_eq(seen["to"], flow.State.PROGRESSION, "state_changed fired")
	assert_false(flow.is_navigation_enabled(), "tests never arm scene swapping")
	flow.free()

func test_each_progression_state_transitions() -> void:
	var flow = _make_flow()
	for st in [flow.State.PROGRESSION, flow.State.ACHIEVEMENTS, flow.State.CHALLENGES]:
		flow.to_state(st)
		assert_eq(flow.state, st)
	flow.free()
