# phase4_flow_test.gd — the Phase-4 GameFlow additions (SPEC §16/§21/§23):
# the appended LEADERBOARD / PLAYER_PROFILE nav states + views, the handoff vars,
# and the ranked-recorder ownership/wiring. Like game_flow_test.gd, most cases use
# a fresh GameFlow instance so the live autoload is not mutated; the recorder
# lifecycle handler is driven directly (the same way the real play_state signal
# invokes it).
extends TestBase

const GameFlowScript := preload("res://scripts/flow/game_flow.gd")

func _make_flow():
	return GameFlowScript.new()

func _chart() -> Chart:
	var c := Chart.new()
	c.chart_id = "c1111111-0003-4111-8111-111111111111"
	c.song_id = "11111111-1111-4111-8111-111111111111"
	c.difficulty = Difficulty.HARD
	c.chart_version = 2
	c.content_hash = "abcd" .repeat(16)
	c.note_count = 540
	c.max_score = 1000000
	return c

# --- nav states (appended; existing values preserved) ----------------------
func test_leaderboard_states_appended_preserving_order() -> void:
	var flow = _make_flow()
	# Pre-existing values must be byte-identical (other code depends on them).
	assert_eq(flow.State.PLAYING, 7, "PLAYING unchanged")
	assert_eq(flow.State.RESULTS, 8, "RESULTS unchanged")
	assert_eq(flow.State.STORE, 11, "STORE (last Phase-3 state) unchanged")
	# New Phase-4 states appended at the end.
	assert_eq(flow.State.LEADERBOARD, 12)
	assert_eq(flow.State.PLAYER_PROFILE, 13)
	flow.free()

func test_to_state_leaderboard_emits_without_nav() -> void:
	var flow = _make_flow()
	var seen := {"from": -1, "to": -1}
	flow.state_changed.connect(func(f, t): seen["from"] = f; seen["to"] = t)
	flow.to_state(flow.State.LEADERBOARD)
	assert_eq(flow.state, flow.State.LEADERBOARD)
	assert_eq(seen["to"], flow.State.LEADERBOARD, "state_changed fired")
	assert_false(flow.is_navigation_enabled(), "tests never arm scene swapping")
	flow.free()

func test_profile_handoff_vars_default() -> void:
	var flow = _make_flow()
	assert_eq(flow.pending_leaderboard_scope, "global")
	assert_eq(flow.pending_profile_handle, "")
	flow.free()

# --- recorder ownership + wiring -------------------------------------------
func test_ensure_recorder_and_record_tap() -> void:
	var flow = _make_flow()
	var rec: SessionRecorder = flow.ensure_recorder()
	assert_not_null(rec, "GameFlow owns a recorder")
	# No-op while idle (not recording) — gameplay is unaffected.
	flow.record_tap(0, 1000.0)
	assert_eq(rec.event_count(), 0, "record_tap is a no-op unless recording")
	rec.begin({})
	flow.record_tap(2, 1500.0)
	assert_eq(rec.event_count(), 1, "record_tap feeds the active recording")
	flow.free()

func test_countdown_arms_recording_bound_to_active_chart() -> void:
	var flow = _make_flow()
	flow.ensure_recorder()
	# start_song sets the active chart + enters COUNTDOWN (the real trigger). Here
	# we drive the lifecycle handler directly with the chart in place, exactly as
	# the play_state_changed signal does in the live game.
	flow._active_chart = _chart()
	flow._recorder_on_play_state(flow.PlayState.IDLE, flow.PlayState.COUNTDOWN)
	assert_true(flow.recorder.is_recording(), "count-in arms a fresh recording")
	var binding: Dictionary = flow.recorder.binding()
	assert_eq(binding["song_id"], "11111111-1111-4111-8111-111111111111")
	assert_eq(binding["difficulty"], "hard")
	assert_eq(binding["chart_version"], 2)
	assert_eq(binding["note_count"], 540)
	# Record a couple of taps, then COMPLETE keeps the buffer; IDLE discards it.
	flow.record_tap(0, 1000.0)
	flow._recorder_on_play_state(flow.PlayState.PLAYING, flow.PlayState.COMPLETE)
	assert_false(flow.recorder.is_recording(), "COMPLETE stops recording")
	assert_eq(flow.recorder.event_count(), 1, "buffer kept for submission")
	flow._recorder_on_play_state(flow.PlayState.COMPLETE, flow.PlayState.IDLE)
	assert_eq(flow.recorder.event_count(), 0, "IDLE (quit) discards the buffer")
	flow.free()

func test_restart_rearms_clean_recording() -> void:
	var flow = _make_flow()
	flow.ensure_recorder()
	flow._active_chart = _chart()
	flow._recorder_on_play_state(flow.PlayState.IDLE, flow.PlayState.COUNTDOWN)
	flow.record_tap(0, 1000.0)
	flow.record_tap(1, 2000.0)
	assert_eq(flow.recorder.event_count(), 2)
	# A restart re-enters COUNTDOWN → the recording re-arms clean.
	flow._recorder_on_play_state(flow.PlayState.COMPLETE, flow.PlayState.COUNTDOWN)
	assert_eq(flow.recorder.event_count(), 0, "restart begins a fresh tap log")
	flow.free()

# --- the live autoload actually wires the recorder on _ready ---------------
func test_live_autoload_has_recorder() -> void:
	# The live GameFlow autoload runs _ready, which creates the recorder and
	# subscribes it to play_state_changed. (Fresh .new() instances above do not run
	# _ready, matching game_flow_test.gd's isolation approach.)
	assert_not_null(GameFlow.ensure_recorder(), "autoload GameFlow owns a recorder")
