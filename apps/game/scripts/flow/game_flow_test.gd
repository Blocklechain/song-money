# game_flow_test.gd — headless tests for the GameFlow gameplay-loop state
# machine (SPEC §4, §23). Exercises the inner PlayState machine
#   IDLE → COUNTDOWN → PLAYING ⇄ PAUSED → COMPLETE
# and the "Conductor end AND all notes resolved" completion rule, with no
# renderer and no real audio.
#
# A fresh GameFlow instance is built per test (load(...).new()) so the live
# autoload singleton is never mutated and tests stay isolated. The count-in is
# driven deterministically via `_advance_countdown`, and note resolution /
# song end are simulated by invoking the same handlers the real subsystem
# signals call — the state logic under test is identical either way.
extends TestBase

const GameFlowScript := preload("res://scripts/flow/game_flow.gd")

# --- helpers ---------------------------------------------------------------

func _make_flow():
	return GameFlowScript.new()

func _make_chart(note_count: int) -> Chart:
	var c := Chart.new()
	c.chart_id = "chart_test"
	c.song_id = "song_test"
	c.difficulty = Difficulty.EASY
	c.audio_duration_ms = 10000
	c.note_count = note_count
	for i in note_count:
		var n := ChartNote.new()
		n.t_ms = (i + 1) * 500
		n.lane = i % Chart.LANE_COUNT
		n.kind = NoteKind.TAP
		c.notes.append(n)
	return c

# Drains the whole count-in so the loop reaches PLAYING.
func _finish_countdown(flow) -> void:
	flow._advance_countdown(flow.COUNTDOWN_MS)

# Simulates every note being judged (resolved) in order.
func _resolve_all_notes(flow, n: int) -> void:
	for i in n:
		flow._on_note_judged(0, 0, 0.0, i)

# --- tests -----------------------------------------------------------------

func test_initial_state_is_idle() -> void:
	var flow = _make_flow()
	assert_eq(flow.play_state, flow.PlayState.IDLE, "fresh GameFlow starts IDLE")
	assert_eq(flow.state, flow.State.BOOT, "fresh GameFlow screen starts BOOT")
	flow.free()

func test_start_song_enters_countdown_then_playing() -> void:
	var flow = _make_flow()
	var chart := _make_chart(4)
	flow.start_song(chart, null)
	assert_eq(flow.play_state, flow.PlayState.COUNTDOWN, "start_song enters COUNTDOWN")
	assert_eq(flow.state, flow.State.PLAYING, "start_song moves screen to PLAYING")
	_finish_countdown(flow)
	assert_eq(flow.play_state, flow.PlayState.PLAYING, "count-in end enters PLAYING")
	flow.free()

func test_countdown_ticks_and_go() -> void:
	var flow = _make_flow()
	var ticks: Array = []
	flow.countdown_tick.connect(func(c: int) -> void: ticks.append(c))
	flow.start_song(_make_chart(2), null)
	# Opening tick emitted on entering the count-in.
	assert_eq(ticks, [3], "count-in opens on 3")
	flow._advance_countdown(1000.0)
	assert_eq(ticks, [3, 2], "after 1s -> 2")
	flow._advance_countdown(1000.0)
	assert_eq(ticks, [3, 2, 1], "after 2s -> 1")
	flow._advance_countdown(1000.0)
	assert_eq(ticks, [3, 2, 1, 0], "GO (0) at zero")
	assert_eq(flow.play_state, flow.PlayState.PLAYING, "GO starts playback")
	flow.free()

func test_pause_resume_cycle() -> void:
	var flow = _make_flow()
	var transitions: Array = []
	flow.play_state_changed.connect(func(_f: int, t: int) -> void: transitions.append(t))
	flow.start_song(_make_chart(3), null)
	_finish_countdown(flow)
	flow.pause()
	assert_eq(flow.play_state, flow.PlayState.PAUSED, "pause -> PAUSED")
	flow.resume()
	assert_eq(flow.play_state, flow.PlayState.PLAYING, "resume -> PLAYING")
	# COUNTDOWN, PLAYING, PAUSED, PLAYING in order.
	assert_eq(transitions, [
		flow.PlayState.COUNTDOWN, flow.PlayState.PLAYING,
		flow.PlayState.PAUSED, flow.PlayState.PLAYING,
	], "play_state transition sequence")
	flow.free()

func test_pause_and_resume_are_guarded() -> void:
	var flow = _make_flow()
	# Cannot pause while IDLE.
	flow.pause()
	assert_eq(flow.play_state, flow.PlayState.IDLE, "pause is a no-op when IDLE")
	flow.start_song(_make_chart(1), null)
	# Cannot pause during the count-in, nor resume when not paused.
	flow.pause()
	assert_eq(flow.play_state, flow.PlayState.COUNTDOWN, "pause is a no-op during COUNTDOWN")
	_finish_countdown(flow)
	flow.resume()
	assert_eq(flow.play_state, flow.PlayState.PLAYING, "resume is a no-op when not PAUSED")
	flow.free()

func test_completion_requires_conductor_end_and_all_notes() -> void:
	var flow = _make_flow()
	var completed: Array = []
	flow.song_complete.connect(func(s: Dictionary) -> void: completed.append(s))
	var chart := _make_chart(3)
	flow.start_song(chart, null)
	_finish_countdown(flow)

	# All notes resolved but the song has NOT ended yet -> still PLAYING.
	_resolve_all_notes(flow, 3)
	assert_eq(flow.play_state, flow.PlayState.PLAYING, "all notes but no song end -> not complete")
	assert_eq(completed.size(), 0, "song_complete not emitted early")

	# Conductor reports the song finished -> now complete.
	flow._on_conductor_finished(chart)
	assert_eq(flow.play_state, flow.PlayState.COMPLETE, "song end + all notes -> COMPLETE")
	assert_eq(flow.state, flow.State.RESULTS, "completion transitions screen to RESULTS")
	assert_eq(completed.size(), 1, "song_complete emitted exactly once")
	flow.free()

func test_completion_waits_for_last_note_when_song_ends_first() -> void:
	var flow = _make_flow()
	var chart := _make_chart(2)
	flow.start_song(chart, null)
	_finish_countdown(flow)
	# Song ends before the final note is resolved.
	flow._on_conductor_finished(chart)
	assert_eq(flow.play_state, flow.PlayState.PLAYING, "song end alone -> not complete")
	flow._on_note_judged(0, 0, 0.0, 0)
	assert_eq(flow.play_state, flow.PlayState.PLAYING, "one note still outstanding")
	flow._on_note_missed(1, 1)
	assert_eq(flow.play_state, flow.PlayState.COMPLETE, "final note resolved -> COMPLETE")
	flow.free()

func test_full_lifecycle_sequence() -> void:
	# The canonical sequence: idle -> countdown -> playing -> paused -> playing -> complete.
	var flow = _make_flow()
	assert_eq(flow.play_state, flow.PlayState.IDLE, "idle")
	var chart := _make_chart(4)
	flow.start_song(chart, null)
	assert_eq(flow.play_state, flow.PlayState.COUNTDOWN, "countdown")
	_finish_countdown(flow)
	assert_eq(flow.play_state, flow.PlayState.PLAYING, "playing")
	flow.pause()
	assert_eq(flow.play_state, flow.PlayState.PAUSED, "paused")
	flow.resume()
	assert_eq(flow.play_state, flow.PlayState.PLAYING, "playing again")
	_resolve_all_notes(flow, 4)
	flow._on_conductor_finished(chart)
	assert_eq(flow.play_state, flow.PlayState.COMPLETE, "complete")
	assert_false(flow.last_results.is_empty(), "results summary populated")
	assert_eq(flow.last_results.get("note_count"), 4, "summary note_count")
	assert_eq(flow.last_results.get("chart_id"), "chart_test", "summary carries chart id")
	flow.free()

func test_restart_resets_the_attempt() -> void:
	var flow = _make_flow()
	var chart := _make_chart(3)
	flow.start_song(chart, null)
	_finish_countdown(flow)
	_resolve_all_notes(flow, 3)
	flow._on_conductor_finished(chart)
	assert_eq(flow.play_state, flow.PlayState.COMPLETE, "reached COMPLETE before restart")

	flow.restart()
	assert_eq(flow.play_state, flow.PlayState.COUNTDOWN, "restart returns to COUNTDOWN")
	assert_eq(flow._notes_resolved, 0, "restart zeroes resolved-note count")
	assert_true(flow.last_results.is_empty(), "restart clears last results")

	# After restart the carried-over 'finished' flag must NOT instantly complete.
	_finish_countdown(flow)
	assert_eq(flow.play_state, flow.PlayState.PLAYING, "restart re-enters PLAYING, not COMPLETE")
	_resolve_all_notes(flow, 3)
	flow._on_conductor_finished(chart)
	assert_eq(flow.play_state, flow.PlayState.COMPLETE, "second attempt completes normally")
	flow.free()

func test_quit_returns_to_board_and_idles_the_loop() -> void:
	var flow = _make_flow()
	flow.start_song(_make_chart(2), null)
	_finish_countdown(flow)
	flow.quit_to_menu()
	assert_eq(flow.play_state, flow.PlayState.IDLE, "quit idles the gameplay loop")
	assert_eq(flow.state, flow.State.WORLD_BOARD, "quit returns to the World Board (home/hub)")
	flow.free()
