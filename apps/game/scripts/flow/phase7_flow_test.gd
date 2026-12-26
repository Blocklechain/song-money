# phase7_flow_test.gd — the Phase-7 GameFlow nav addition + account-deletion
# reachability (SPEC §14/§15; Apple App-Store Guideline 5.1.1(v) — in-app account
# deletion must be reachable). Like the Phase-3/4/5 flow tests, a fresh GameFlow
# instance is used so the live autoload is not mutated, and scene swapping stays
# off (tests never arm navigation).
extends TestBase

const GameFlowScript := preload("res://scripts/flow/game_flow.gd")

func _make_flow():
	return GameFlowScript.new()

func test_settings_state_appended_preserving_order() -> void:
	var flow = _make_flow()
	# Every pre-existing value must be byte-identical (other code depends on them).
	assert_eq(flow.State.PLAYING, 7, "PLAYING unchanged")
	assert_eq(flow.State.PROGRESSION, 14, "Phase-5 PROGRESSION unchanged")
	assert_eq(flow.State.ACHIEVEMENTS, 15, "Phase-5 ACHIEVEMENTS unchanged")
	assert_eq(flow.State.CHALLENGES, 16, "Phase-5 CHALLENGES unchanged")
	# New Phase-7 state appended at the very end.
	assert_eq(flow.State.SETTINGS, 17, "SETTINGS appended at the end")
	flow.free()

func test_settings_view_registered() -> void:
	var flow = _make_flow()
	assert_eq(flow._view_for(flow.State.SETTINGS), "res://scenes/settings/settings_hub.tscn",
		"SETTINGS resolves to the self-contained settings hub")
	flow.free()

func test_to_state_settings_transitions_without_nav() -> void:
	var flow = _make_flow()
	flow.to_state(flow.State.SETTINGS)
	assert_eq(flow.state, flow.State.SETTINGS)
	assert_false(flow.is_navigation_enabled(), "tests never arm scene swapping")
	flow.free()

# The App-Store requirement: Settings → Account & Privacy is reachable, and that
# screen hosts the account-deletion request (grace window + confirmation).
func test_settings_hub_reaches_account_deletion_screen() -> void:
	var hub = load("res://scenes/settings/settings_hub.tscn").instantiate()
	hub._ready()
	assert_true(hub.get("ACCOUNT_SETTINGS") != null, "the hub wires in the Account & Privacy screen")
	hub._open(hub.ACCOUNT_SETTINGS)
	assert_not_null(hub._active_child, "Account & Privacy opens as a hub sub-screen")
	assert_true(hub._active_child.has_method("_on_request_deletion"),
		"the reachable screen is the one with the account-deletion request")
	assert_false(hub._menu.visible, "menu hidden while the account screen is open")
	# Its Back (closed signal) returns to the hub.
	hub._active_child.closed.emit()
	assert_null(hub._active_child, "account screen closed")
	assert_true(hub._menu.visible, "hub menu shown again")
	hub.free()
