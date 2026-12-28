# GameFlow (autoload singleton) — top-level scene/flow state machine (SPEC §2A)
# plus the gameplay-loop state machine (SPEC §4: countdown, pause/restart,
# results).
#
# ============================================================================
# OWNED BY THE GODOT-GAMEPLAY / UI (flow) AGENT — Phase 2.
# Replaces the architecture stub. Keeps every member of the ARCHITECTURE.md
# contract (enum State, to_state, start_song, state, state_changed) byte-for-byte
# and ADDS the inner gameplay-loop machine the play experience needs. Access the
# subsystems (Conductor/Judge/ScoreKeeper) only through their documented public
# API — this file never reaches into their internals.
# ============================================================================
#
# Two layers, deliberately separate:
#
#   * `State`      — the high-level SCREEN the player is on (boot → … → results).
#                    Driven by `to_state()`; mirrored onto SignalBus.flow_state_changed.
#   * `PlayState`  — the inner GAMEPLAY LOOP while on the PLAYING screen:
#                    IDLE → COUNTDOWN → PLAYING ⇄ PAUSED → COMPLETE.
#                    This is the part exercised headlessly by game_flow_test.gd.
#
# SPEC §5 (CRITICAL) note: the authoritative MUSIC clock is owned by Conductor and
# is audio-position-driven. GameFlow NEVER times the song. The only place it uses
# frame delta is the pre-roll COUNT-IN (3·2·1·GO) that runs *before* audio starts
# — a UI pre-roll, not the music clock. Playback timing begins when Conductor.start
# is called at the end of the count-in and is Conductor's responsibility thereafter.
#
# No `class_name` (collides with autoload global `GameFlow`). Access as `GameFlow`.
extends Node

# The high-level screens of the mobile game (SPEC §2A). PLAYING is the gameplay
# scene driven by Conductor/Judge/ScoreKeeper.
#
# Phase-3 additive note: DISCOVER was reserved in Phase 2 and is now the catalog
# browse screen; SONG_DETAIL, WALLET and STORE are appended (at the END so every
# existing enum value is preserved) for the catalog/economy surfaces (SPEC §8/§10).
# The gameplay/PLAYING path is unchanged.
# Phase-4 additive note: LEADERBOARD and PLAYER_PROFILE are appended (again at the
# END so every existing enum value is preserved) for the ranked-board + player
# profile screens (SPEC §16/§21). The gameplay/PLAYING path is unchanged.
# Phase-5 additive note: PROGRESSION, ACHIEVEMENTS and CHALLENGES are appended
# (again at the END so every existing enum value is preserved: PLAYING=7,
# LEADERBOARD=12, PLAYER_PROFILE=13, PROGRESSION=14, ACHIEVEMENTS=15,
# CHALLENGES=16) for the progression/retention screens (SPEC §9/§21). The
# gameplay/PLAYING path is unchanged.
# Phase-7 additive note: SETTINGS is appended (again at the END so every existing
# enum value is preserved: PLAYING=7, PROGRESSION=14, ACHIEVEMENTS=15,
# CHALLENGES=16, SETTINGS=17) so the self-contained Settings hub (visualizer
# palette, accessibility, and the App-Store-required Account & Privacy / account
# deletion screen — SPEC §14/§15, Apple 5.1.1(v)) is reachable via navigation.
# World-Tour additive note: TOUR is appended at the END (=18) so every existing
# enum value is preserved. It is the 3D board meta screen (docs/design/
# world-tour-meta.md); the gameplay/PLAYING path is unchanged.
# World-Board additive note: EVENT_GAME is appended at the END (every existing
# enum value preserved) — it is the musical event mini-game launched when the
# token lands on one of the board's event tiles (World Board spec).
enum State { BOOT, SPLASH, MENU, DISCOVER, SONG_SELECT, DIFFICULTY_SELECT, CALIBRATION, PLAYING, RESULTS, SONG_DETAIL, WALLET, STORE, LEADERBOARD, PLAYER_PROFILE, PROGRESSION, ACHIEVEMENTS, CHALLENGES, SETTINGS, TOUR, TOUR_SOCIAL, WORLD_BOARD, EVENT_GAME }

# The inner gameplay-loop phases while on the PLAYING screen (SPEC §4).
#   IDLE      — no attempt active.
#   COUNTDOWN — pre-roll count-in; audio has NOT started.
#   PLAYING   — audio playing, notes live.
#   PAUSED    — audio + clock frozen by Conductor; pause menu up.
#   COMPLETE  — song ended and every note resolved; results handed off.
enum PlayState { IDLE, COUNTDOWN, PLAYING, PAUSED, COMPLETE }

# Count-in length before the song starts (SPEC §4 "countdown"). 3 → 2 → 1 → GO.
const COUNTDOWN_MS := 3000.0

# --- Contract signals (ARCHITECTURE.md — do not change) --------------------
signal state_changed(from_state: int, to_state: int)

# --- Gameplay-loop signals (additive; documented here + in scripts/README) --
# Inner PlayState transition.
signal play_state_changed(from_state: int, to_state: int)
# Count-in tick: 3, 2, 1, then 0 == "GO" (the instant playback begins). UI only.
signal countdown_tick(count: int)
# Song finished and every note resolved; payload is the results summary
# (see `_build_summary`). GameFlow also transitions the screen to State.RESULTS.
signal song_complete(summary: Dictionary)

# --- Public state (read-only to consumers) ---------------------------------
var state: int = State.BOOT
var play_state: int = PlayState.IDLE
# The most recent completed-attempt summary, for the results screen to read.
var last_results: Dictionary = {}
# The difficulty the song-select screen chose; read by the gameplay scene's
# _ready to autostart that chart. Set by the select screen just before
# to_state(PLAYING); cleared when returning to song select.
var pending_difficulty: String = ""
# Phase-3 (catalog nav) handoff: the song a catalog card chose, read by the
# song-detail screen's _ready to load that song (mirrors pending_difficulty).
# Set by the catalog screen just before to_state(SONG_DETAIL).
var pending_song_id: String = ""
# Phase-5 (visualizer) handoff: the chosen song's artist VisualizerConfig dict
# ({mode, intensity, palette}), read by the gameplay scene to drive the shared
# VisualizerHost (SPEC §7). Mirrors pending_difficulty; set by the song-detail
# screen just before to_state(PLAYING) and cleared on return to song select. Empty
# → the gameplay scene uses the brand default (bars + brand palette).
var pending_visualizer: Dictionary = {}
# Phase-4 (leaderboard nav) handoffs (mirror the pattern above):
#   pending_leaderboard_scope — "global"/"song"/"difficulty" for the board screen.
#   pending_profile_handle    — the username the profile screen loads in _ready.
# Set by the navigating screen just before to_state(LEADERBOARD / PLAYER_PROFILE).
var pending_leaderboard_scope: String = "global"
var pending_profile_handle: String = ""
# Adaptive-difficulty handoff (SPEC §9; docs/design/world-tour-meta.md §3.8).
# Mirrors the pending_* pattern: a CASUAL launch sets these just before
# to_state(PLAYING); a RANKED launch leaves them at the defaults so ranked play
# is always Strict (assist 0 ≡ JudgmentWindows.defaults()) and leaderboard-
# comparable. `pending_assist_level` picks the JudgmentWindows tier;
# `pending_dynamic_assist` arms the in-song struggle director (eases further, one
# way, when the player is clearly struggling). Both default OFF so every existing
# flow and headless test is byte-for-byte unchanged.
var pending_assist_level: int = 0
var pending_dynamic_assist: bool = false
# One-shot clip length (ms) for the next launch: the board's "play-song" clips
# (Play Music + card replays) set 60000 so only a 60s slice plays; 0 = full track
# (Emblade's Challenge, song-select). play() consumes and resets this to 0 so it
# can never leak into a later launch.
var pending_clip_ms: int = 0
# The live in-song easing director (null unless pending_dynamic_assist armed).
var _director = null

# --- World-Tour gig handoff (Phase C; docs/design/world-tour-meta.md §3.4) ----
# When the board launches a venue gig it stores the gig context here, then
# to_state(PLAYING). The gameplay scene plays normally, marks the gig "played"
# on completion (stamping the ranked submission id when one exists), and on
# Continue returns to State.TOUR instead of SONG_SELECT — the board then resolves
# the gig SERVER-AUTHORITATIVELY (Api.tour_resolve_gig) and shows the reward.
# Empty ({}) means no gig is in flight, so every non-tour flow is unchanged.
var pending_tour_gig: Dictionary = {}

func start_tour_gig(ctx: Dictionary) -> void:
	pending_tour_gig = ctx.duplicate(true)
	pending_tour_gig["active"] = true
	pending_tour_gig["played"] = false
	pending_tour_gig["submission_id"] = String(ctx.get("submission_id", ""))

func is_tour_gig_active() -> bool:
	return bool(pending_tour_gig.get("active", false))

# Record that the gig's song finished. submission_id is "" offline / unranked;
# filled from the ranked SubmissionResult when one comes back.
func mark_tour_gig_played(submission_id: String = "") -> void:
	if not is_tour_gig_active():
		return
	pending_tour_gig["played"] = true
	if submission_id != "":
		pending_tour_gig["submission_id"] = submission_id

func clear_tour_gig() -> void:
	pending_tour_gig = {}

# --- Board event mini-game handoff -----------------------------------------
# When the token lands on an event tile the board stores {kind, return_to} here
# and to_state(EVENT_GAME). The mini-game scene runs, writes its {coins,dice,
# score} into pending_event.result, and returns to `return_to`; the board reads
# the result on return, grants it, and clears. Empty ({}) means no event pending.
var pending_event: Dictionary = {}

func start_board_event(kind: int, return_to: int) -> void:
	pending_event = {"kind": kind, "return_to": return_to, "result": {}}

func finish_board_event(result: Dictionary) -> void:
	if not pending_event.is_empty():
		pending_event["result"] = result.duplicate(true)

func clear_board_event() -> void:
	pending_event = {}

# --- Navigation (scene-swap) layer -----------------------------------------
# Full-screen view scene per State. Only the states a player lands on as a
# standalone screen have a view here. PLAYING is the assembled gameplay scene,
# which owns the in-gameplay overlays (count-in / pause) AND the RESULTS
# presentation internally — so RESULTS deliberately has no separate view and
# to_state(RESULTS) performs no swap (the gameplay scene stays up and shows its
# own results overlay).
const _VIEWS := {
	State.SPLASH: "res://scenes/flow/splash.tscn",
	State.SONG_SELECT: "res://scenes/flow/song_select.tscn",
	State.PLAYING: "res://scenes/game/game.tscn",
	# Phase-3 catalog/economy surfaces (SPEC §8/§10). Additive; the PLAYING path
	# above is untouched. RESULTS still has no view (the gameplay scene owns it).
	# Discover (catalog browse) + Song-Detail removed — the catalog is the AI set
	# assigned to each World Board, reached by playing the board, not browsed.
	State.WALLET: "res://scenes/economy/wallet.tscn",
	State.STORE: "res://scenes/economy/store.tscn",
	# Phase-4 leaderboard surfaces (SPEC §16/§21). Additive; the PLAYING path above
	# is untouched. A later build agent creates these scenes — until then the swap
	# no-ops gracefully (_apply_view push_warnings on a missing scene). RESULTS still
	# has no view (the gameplay scene owns it).
	State.LEADERBOARD: "res://scenes/leaderboard/leaderboard.tscn",
	State.PLAYER_PROFILE: "res://scenes/leaderboard/player_profile.tscn",
	# Phase-5 progression/retention surfaces (SPEC §9/§21). Additive; the PLAYING
	# path above is untouched. RESULTS still has no view (the gameplay scene owns
	# it). The progression screens read SERVER-authoritative state only.
	State.PROGRESSION: "res://scenes/progression/progression.tscn",
	State.ACHIEVEMENTS: "res://scenes/progression/achievements.tscn",
	State.CHALLENGES: "res://scenes/progression/challenges.tscn",
	# Phase-7 Settings hub (SPEC §14/§15; Apple 5.1.1(v)). Additive; the PLAYING
	# path above is untouched. The hub opens the Account & Privacy screen (terms,
	# consent, data export, and account DELETION with its grace window) as a
	# self-contained sub-screen, so account deletion is reachable in-app.
	State.SETTINGS: "res://scenes/settings/settings_hub.tscn",
	# Calibration (SPEC §5). Opened from the Settings hub; previously orphaned (its
	# own "done" targeted the dead MENU state and nothing routed in). Registering a
	# view makes it a first-class destination.
	State.CALIBRATION: "res://scenes/calibration/calibration.tscn",
	# The legacy World-Tour board + social screens were removed; the World Board is
	# the home/hub. (The TOUR/TOUR_SOCIAL enum values are retained but unmapped.)
	# The World Board — the dice/landmark main screen & home/hub (World Board spec).
	# The 3D board game: rhythm play earns dice → roll → move → land rewards →
	# upgrade landmarks → complete → unlock the next board.
	State.WORLD_BOARD: "res://scenes/board/world_board.tscn",
	# The musical event mini-game (3 kinds), launched from a board event tile.
	State.EVENT_GAME: "res://scenes/board/event_game.tscn",
}

# Additively-registered views (Phase-3 build agents may register extra screens
# without editing this file). Consulted before _VIEWS in _apply_view.
var _extra_views: Dictionary = {}

# Scene swapping stays OFF until boot.gd opts in via enable_navigation(). No
# headless test calls it, so to_state stays purely state + signals in tests
# (its documented side-effect-free contract). The real game arms it at boot.
var _navigation_enabled: bool = false
var _current_view_state: int = -1

# --- Active-attempt context -------------------------------------------------
var _active_chart: Chart = null
var _active_audio: AudioStream = null
var _active_windows: JudgmentWindows = null

# --- Phase-4 ranked input recording (SPEC §16) ------------------------------
# GameFlow OWNS the ranked input recorder (the client half of competitive
# integrity). It is armed when a new attempt's count-in begins and cleared when
# the loop goes idle — wired from GameFlow's OWN play_state signal in `_ready`, so
# no Phase-2 gameplay method body changes. The gameplay scene feeds it taps via
# `record_tap` (one additive line in scenes/game/game.gd). A ranked flow binds a
# server session (`recorder.bind_session`) and submits `recorder` on completion;
# a casual/unranked play just leaves the buffer unused. See scripts/session/.
var recorder: SessionRecorder = null

# --- Count-in + completion bookkeeping -------------------------------------
var _countdown_remaining_ms: float = 0.0
var _last_emitted_count: int = -1
var _notes_total: int = 0
var _notes_resolved: int = 0
var _conductor_finished: bool = false

# ============================================================================
# Phase-4 ranked recorder wiring (additive; no Phase-2 body changes)
# ============================================================================

# Autoload init: create the recorder and subscribe it to GameFlow's OWN gameplay
# signals so recording follows the existing loop without touching start_song /
# restart / complete. Runs once in the live game. (Under the headless --script
# test runner autoload _ready does not fire, so tests that exercise the recorder
# call `ensure_recorder()` / drive it explicitly — the recorder has no tree
# dependency.)
func _ready() -> void:
	ensure_recorder()
	if not play_state_changed.is_connected(_recorder_on_play_state):
		play_state_changed.connect(_recorder_on_play_state)

# Lazily create the recorder (so a headless test can use it without _ready).
func ensure_recorder() -> SessionRecorder:
	if recorder == null:
		recorder = SessionRecorder.new()
	return recorder

# Feed one tap to the recorder (observation-only; SPEC §16). Called by the
# gameplay scene's input handler with the same (lane, Conductor song-time) it
# hands to Judge.judge_hit — never affects judging. No-op unless recording.
func record_tap(lane: int, event_time_ms: float) -> void:
	if recorder != null:
		recorder.record(lane, event_time_ms)

# A new attempt's count-in begins → arm a fresh recording bound to the active
# chart. Loop goes idle (quit) → discard it. COMPLETE keeps the buffer so a ranked
# flow can submit it.
func _recorder_on_play_state(_from_state: int, to_state_value: int) -> void:
	ensure_recorder()
	if to_state_value == PlayState.COUNTDOWN:
		recorder.begin(_recorder_binding())
	elif to_state_value == PlayState.COMPLETE:
		recorder.finish()
	elif to_state_value == PlayState.IDLE:
		recorder.clear()

# The chart identity the current recording is bound to (from the active chart).
# A ranked flow enriches this with the server session via recorder.bind_session().
func _recorder_binding() -> Dictionary:
	if _active_chart == null:
		return {}
	return {
		"song_id": _active_chart.song_id,
		"difficulty": _active_chart.difficulty,
		"chart_id": _active_chart.chart_id,
		"chart_version": _active_chart.chart_version,
		"content_hash": _active_chart.content_hash,
		"note_count": _active_chart.note_count,
		"max_score": _active_chart.max_score,
	}

# ============================================================================
# SCREEN STATE (ARCHITECTURE.md contract)
# ============================================================================

# Transitions to `next_state`, broadcasts it, and — when navigation is armed
# (the real game; see enable_navigation) — swaps in that state's full-screen view
# if it has one. Headless tests never arm navigation, so there it manages state +
# signals only, with no dependency on a scene existing (its original contract).
func to_state(next_state: int) -> void:
	var previous := state
	state = next_state
	state_changed.emit(previous, next_state)
	SignalBus.flow_state_changed.emit(previous, next_state)
	if _navigation_enabled:
		_apply_view(next_state)

# Opt into live scene swapping. Called once by boot.gd in the running game; never
# by tests. Idempotent.
func enable_navigation() -> void:
	_navigation_enabled = true

# True when to_state swaps full-screen scenes (the running game). Lets scenes
# that embed their own fallback UI (e.g. game.tscn's select overlay) know whether
# GameFlow will swap them out or they must present that UI themselves.
func is_navigation_enabled() -> bool:
	return _navigation_enabled

# Swap the current full-screen scene to the view registered for `target_state`.
# No-ops when the state has no registered view (e.g. RESULTS, which the gameplay
# scene presents internally) or when that view is already showing (e.g.
# start_song's own to_state(PLAYING) while the gameplay scene is already up — so
# we never reload it mid-attempt).
# Register (or override) the view scene for a state at runtime — the additive
# path for Phase-3+ build agents who add a screen without editing this file.
func register_view(state: int, scene_path: String) -> void:
	_extra_views[state] = scene_path

# Resolve the scene path for a state (runtime registrations win over the const).
func _view_for(state: int) -> String:
	if _extra_views.has(state):
		return _extra_views[state]
	if _VIEWS.has(state):
		return _VIEWS[state]
	return ""

func _apply_view(target_state: int) -> void:
	var view_path := _view_for(target_state)
	if view_path == "":
		return
	if target_state == _current_view_state:
		return
	var tree := get_tree()
	if tree == null:
		return
	var packed := load(view_path) as PackedScene
	if packed == null:
		push_warning("GameFlow: missing view scene for state %d (%s)" % [target_state, view_path])
		return
	_current_view_state = target_state
	# Defer the swap to idle. to_state is called from _ready (boot) and from button
	# handlers; running change_scene_to_packed inline there removes the outgoing
	# scene while the tree is still "busy adding/removing children" and errors.
	# call_deferred runs it once the current call stack unwinds, which is safe.
	tree.change_scene_to_packed.call_deferred(packed)

# ============================================================================
# GAMEPLAY LOOP (SPEC §4)
# ============================================================================

# Enters gameplay for `chart` with `audio`: arms Judge + ScoreKeeper, moves the
# SCREEN to PLAYING, then begins the count-in. Audio playback itself starts only
# when the count-in reaches GO (see `_begin_playback`).
func start_song(chart: Chart, audio: AudioStream) -> void:
	if chart == null:
		push_warning("GameFlow.start_song: null chart ignored.")
		return
	_active_chart = chart
	_active_audio = audio
	# Assist tier from the casual handoff (0 == defaults() for ranked/tests).
	_active_windows = JudgmentWindows.for_assist(pending_assist_level)
	_director = AdaptiveDifficulty.new_director() if pending_dynamic_assist else null
	_notes_total = chart.note_count if chart.note_count > 0 else chart.notes.size()
	_notes_resolved = 0
	_conductor_finished = false
	last_results = {}

	Judge.setup(chart, _active_windows)
	ScoreKeeper.reset(chart)
	_connect_subsystems()

	to_state(State.PLAYING)
	_begin_countdown()

# Pauses the active song (SPEC §4). Only valid mid-play; freezes the music clock
# via Conductor (GameFlow never touches get_tree().paused — the pause menu must
# stay interactive).
func pause() -> void:
	if play_state != PlayState.PLAYING:
		return
	Conductor.pause()
	_set_play_state(PlayState.PAUSED)

# Resumes from PAUSED back into PLAYING.
func resume() -> void:
	if play_state != PlayState.PAUSED:
		return
	Conductor.resume()
	_set_play_state(PlayState.PLAYING)

# Restarts the current attempt from the top (SPEC §4). Valid from PLAYING,
# PAUSED or COMPLETE. Resets Judge/ScoreKeeper and completion bookkeeping, then
# runs the count-in again.
func restart() -> void:
	if _active_chart == null:
		push_warning("GameFlow.restart: no active chart.")
		return
	Conductor.restart()
	Judge.setup(_active_chart, _active_windows)
	ScoreKeeper.reset(_active_chart)
	_notes_resolved = 0
	_conductor_finished = false
	last_results = {}
	_begin_countdown()

# Abandons the attempt and returns to song select (pause-menu "Quit").
func quit_to_menu() -> void:
	Conductor.stop()
	_disconnect_subsystems()
	_active_chart = null
	_active_audio = null
	_notes_total = 0
	_notes_resolved = 0
	_conductor_finished = false
	_set_play_state(PlayState.IDLE)
	# The World Board is the home/hub — quitting a gig returns there.
	to_state(State.WORLD_BOARD)

# ============================================================================
# Count-in (pre-roll; NOT the music clock — SPEC §5)
# ============================================================================

func _begin_countdown() -> void:
	_countdown_remaining_ms = COUNTDOWN_MS
	_last_emitted_count = -1
	_set_play_state(PlayState.COUNTDOWN)
	# Emit the opening "3" immediately (advance by zero).
	_advance_countdown(0.0)

# Drains the pre-roll by `ms`, emitting a `countdown_tick` whenever the whole-
# second count changes, and starting playback when it hits zero. Split out from
# `_process` so a headless test can drive the count-in deterministically.
func _advance_countdown(ms: float) -> void:
	if play_state != PlayState.COUNTDOWN:
		return
	_countdown_remaining_ms -= ms
	var c := int(ceil(_countdown_remaining_ms / 1000.0))
	c = clampi(c, 0, int(COUNTDOWN_MS / 1000.0))
	if c != _last_emitted_count:
		_last_emitted_count = c
		countdown_tick.emit(c)
	if _countdown_remaining_ms <= 0.0:
		_begin_playback()

func _begin_playback() -> void:
	if play_state != PlayState.COUNTDOWN:
		return
	# Hand the authoritative clock to Conductor; from here it owns song timing.
	Conductor.start(_active_chart, _active_audio)
	_set_play_state(PlayState.PLAYING)

func _process(delta: float) -> void:
	# The count-in is the only thing GameFlow advances with frame delta, and only
	# before audio starts. Everything timing-critical lives in Conductor (SPEC §5).
	if play_state == PlayState.COUNTDOWN:
		_advance_countdown(delta * 1000.0)

# ============================================================================
# Completion detection — Conductor end AND every note resolved (SPEC §4)
# ============================================================================

func _on_note_judged(_lane: int, judgment: int, _delta_ms: float, _note_index: int) -> void:
	_feed_director(judgment)
	_on_note_resolved()

func _on_note_missed(_lane: int, _note_index: int) -> void:
	_feed_director(JudgmentWindows.Judgment.MISS)
	_on_note_resolved()

# Feed one judgment to the in-song struggle director (casual + dynamic-assist
# only). When it signals the player is struggling, ease the LIVE windows one step
# — Judge holds this very resource by reference, so widening its fields takes
# effect on the next hit. One-way: it never tightens mid-song.
func _feed_director(judgment: int) -> void:
	if _director == null or _active_windows == null:
		return
	if _director.observe(judgment) > 0:
		_active_windows.perfect_ms *= 1.25
		_active_windows.great_ms *= 1.25
		_active_windows.good_ms *= 1.25
		_active_windows.miss_ms *= 1.25

func _on_note_resolved() -> void:
	if play_state == PlayState.IDLE or play_state == PlayState.COMPLETE:
		return
	_notes_resolved += 1
	_check_complete()

func _on_conductor_finished(_chart: Chart) -> void:
	_conductor_finished = true
	_check_complete()

# The song is complete only when BOTH the audio has ended AND every note has been
# judged or missed — never on one alone.
func _check_complete() -> void:
	if play_state == PlayState.COMPLETE or play_state == PlayState.IDLE:
		return
	if _conductor_finished and _notes_resolved >= _notes_total:
		_enter_complete()

func _enter_complete() -> void:
	last_results = _build_summary()
	_set_play_state(PlayState.COMPLETE)
	song_complete.emit(last_results)
	to_state(State.RESULTS)

func _build_summary() -> Dictionary:
	var summary := {
		"chart_id": "",
		"song_id": "",
		"difficulty": "",
		"note_count": _notes_total,
		"notes_resolved": _notes_resolved,
		"score": ScoreKeeper.score,
		"accuracy": ScoreKeeper.accuracy,
		"grade": ScoreKeeper.grade(),
		"max_combo": ScoreKeeper.max_combo,
		"counts": ScoreKeeper.counts.duplicate(),
		"full_combo": ScoreKeeper.is_full_combo(),
		"perfect_play": ScoreKeeper.is_perfect_play(),
	}
	if _active_chart != null:
		summary["chart_id"] = _active_chart.chart_id
		summary["song_id"] = _active_chart.song_id
		summary["difficulty"] = _active_chart.difficulty
	return summary

# ============================================================================
# Internals
# ============================================================================

func _set_play_state(next_play_state: int) -> void:
	if next_play_state == play_state:
		return
	var previous := play_state
	play_state = next_play_state
	play_state_changed.emit(previous, next_play_state)

func _connect_subsystems() -> void:
	if not Judge.note_judged.is_connected(_on_note_judged):
		Judge.note_judged.connect(_on_note_judged)
	if not Judge.note_missed.is_connected(_on_note_missed):
		Judge.note_missed.connect(_on_note_missed)
	if not Conductor.finished.is_connected(_on_conductor_finished):
		Conductor.finished.connect(_on_conductor_finished)

func _disconnect_subsystems() -> void:
	if Judge.note_judged.is_connected(_on_note_judged):
		Judge.note_judged.disconnect(_on_note_judged)
	if Judge.note_missed.is_connected(_on_note_missed):
		Judge.note_missed.disconnect(_on_note_missed)
	if Conductor.finished.is_connected(_on_conductor_finished):
		Conductor.finished.disconnect(_on_conductor_finished)
