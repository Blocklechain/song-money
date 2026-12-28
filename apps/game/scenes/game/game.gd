# GameScene — the assembled Phase-2 gameplay loop (SPEC §2A, §4, §5, §7).
#
# This is the INTEGRATION seam for Phase 2: it is the single scene that composes
# every subsystem the specialist agents built into one playable loop, and wires
# the connections that no single subsystem owns:
#
#   visualizer (behind)  ── VisualizerHost (scripts/visualizer/visualizer_host.gd) (SPEC §7)
#   playfield            ── scenes/gameplay/playfield.tscn           (SPEC §4)
#   lane input           ── LaneInput  (scripts/input/lane_input.gd) (SPEC §4/§5)
#   countdown overlay    ── scenes/flow/countdown_overlay.tscn       (SPEC §4)
#   pause menu           ── scenes/flow/pause_menu.tscn              (SPEC §4)
#   results screen       ── scenes/results/results_screen.tscn       (SPEC §4)
#
# The AUTHORITATIVE music clock is the `Conductor` autoload (SPEC §5); GameFlow
# owns the count-in + completion machine; Judge maps taps → judgments; ScoreKeeper
# folds judgments into the normalized score. This scene only CONNECTS them:
#
#   1. LaneInput.lane_pressed  → Judge.judge_hit(lane, song_time)   (input → judge)
#   2. SignalBus.note_judged   → ScoreKeeper.apply(judgment)        (judge → score)
#      SignalBus.note_missed   → ScoreKeeper.apply(MISS)
#   3. Judge.process_time(Conductor.song_time_ms()) every frame     (auto-miss)
#   4. GameFlow.song_complete  → show the results screen            (→ results)
#
# Nothing here times the song; the playfield and this script both READ
# Conductor.song_time_ms() and never use frame delta as a timeline (SPEC §5).
#
# Difficulty-selectable (SPEC §4): a lightweight select overlay loads the chosen
# bundled fixture chart + audio and hands them to GameFlow.start_song(). It can
# also be launched directly (headless / autostart) via `play(difficulty)`.
extends Control

const FIXTURE_DIR := "res://assets/fixtures"
const FIXTURE_AUDIO := FIXTURE_DIR + "/fixture_song.ogg"

# Brand palette (SPEC §3).
const C_BG := Color("05060f")
const C_VIOLET := Color("7c3aed")
const C_CYAN := Color("06b6d4")
const C_MAGENTA := Color("ec4899")
const C_TEXT := Color("eef0ff")
const C_MUTED := Color("8b8fb0")

# Autostart a difficulty immediately on _ready (handy for `--run` / previews):
# one of "easy" / "medium" / "hard". Empty = show the difficulty-select overlay.
@export var autostart_difficulty: String = ""

var _viz_host: VisualizerHost = null
var _perf_fx: PerformanceFx = null
var _playfield: Control
var _lane_input: LaneInput
var _countdown: Control
var _pause_menu: Control
var _select_overlay: Control
var _results: Control

var _chart: Chart = null
var _audio: AudioStream = null
var _active := false
var _built := false

# Phase-4 RANKED coordinator (SPEC §16). Strictly additive to the Phase-2 loop:
# it opens a ranked session at play start (binding the GameFlow-owned recorder),
# submits the recorded tap stream on completion, and surfaces the AUTHORITATIVE
# server placement on the results screen — never altering gameplay/judgment/
# scoring. Lazily created; injectable so a headless test can supply a fake
# SessionService (see scripts/flow/phase4_ranked_integration_test.gd).
var _ranked: RankedSessionClient = null

func _ready() -> void:
	build()
	# Launch target, in priority order: an explicit export (editor/preview), then
	# the difficulty the song-select screen handed to GameFlow (the real flow).
	# Falling back to the in-scene difficulty overlay keeps running game.tscn
	# directly (empty autostart, no pending choice) a usable dev affordance.
	var want := autostart_difficulty
	if want == "":
		want = GameFlow.pending_difficulty
	if want != "":
		# Stream the picked song's assets into the cache before play() loads them,
		# so a World-Tour gig / Emblade challenge plays the REAL track on first land
		# instead of the fixture. A no-op when already cached, offline, or no origin
		# is configured — play()'s fixture fallback still covers those. _ready can
		# await; play() stays synchronous (bool) for its callers/tests.
		await _ensure_song_streamed(GameFlow.pending_song_id, want)
		play(want)
	else:
		_show_select(true)

# Compose + wire the scene. Called from _ready in normal use; idempotent and
# tree-independent so a headless smoke test can build it without waiting for the
# node to enter the scene tree (child sub-scenes still run their own _ready when
# this scene actually enters a running tree). Safe to call more than once.
func build() -> void:
	if _built:
		return
	_built = true
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_background()
	_compose_scene()
	_wire_signals()

# ===========================================================================
# Composition
# ===========================================================================
func _build_background() -> void:
	# Premium animated environment sitting BEHIND the reactive VisualizerHost
	# (which pins itself to z_index -10). An opaque near-black fill here previously
	# drew IN FRONT of the host (z 0 > -10) and occluded the visualizer entirely —
	# so gameplay looked flat/near-black. z -20 keeps this layer behind the host,
	# letting the music-reactive visualizer read on top of a colourful base and
	# honouring the no-black-backgrounds direction.
	add_child(SmBackground.make(SmBackground.DEFAULT_TOP, SmBackground.DEFAULT_BOTTOM,
		SmBackground.DEFAULT_ACCENT, -20))

func _compose_scene() -> void:
	# Reactive visualizer (SPEC §7). Mount the shared VisualizerHost — NOT a single
	# hard-wired mode — so the artist-selected mode + palette + intensity for the
	# current song can drive real gameplay (clamped by the player's accessibility /
	# perf settings). The host owns the ONE audio-spectrum tap, pins itself BEHIND
	# gameplay (z_index = -10), ignores input, and ceilings its opacity by
	# gameplay_dim, so it never touches readability, sync or input. It mounts the
	# brand default (bars + brand palette) on ready; per-song config is applied in
	# play() once the song is known (empty config → brand default, no regression).
	_viz_host = VisualizerHost.new()
	_viz_host.name = "VisualizerHost"
	add_child(_viz_host)   # first child → drawn behind the gameplay lanes
	# Idempotent setup now (not on the deferred _ready) so the behind/input-ignore
	# constraints + the default mode are in place the instant the scene composes —
	# build() is used headlessly before nodes enter the tree (see game_scene_test).
	_viz_host.ensure_ready()

	# Performance feedback effect: a background that glows when the player is doing
	# well and flashes red + staticky on a miss (visual only). Sits behind the lanes
	# (z -5) above the music visualizer (z -10) — it reacts, never obscures.
	_perf_fx = PerformanceFx.new()
	_perf_fx.name = "PerformanceFx"
	add_child(_perf_fx)

	# Playfield renders the four lanes + notes; it self-arms on
	# SignalBus.song_started (SPEC §4).
	_playfield = _instance_scene("res://scenes/gameplay/playfield.tscn")
	if _playfield != null:
		add_child(_playfield)

	# Lane input: multitouch + keyboard → lane hits stamped with the Conductor's
	# compensated clock (SPEC §5). It reads the live viewport for its touch field.
	_lane_input = LaneInput.new()
	_lane_input.name = "LaneInput"
	add_child(_lane_input)

	# Count-in overlay (3·2·1·GO) + pause menu. Both are self-driven from GameFlow.
	_countdown = _instance_scene("res://scenes/flow/countdown_overlay.tscn")
	if _countdown != null:
		add_child(_countdown)
	_pause_menu = _instance_scene("res://scenes/flow/pause_menu.tscn")
	if _pause_menu != null:
		add_child(_pause_menu)

	_build_select_overlay()

# Apply the current song's artist-selected VisualizerConfig to the host, clamped
# by the player's shared accessibility/perf settings (SPEC §7). The config is a
# plain dict ({mode, intensity, palette}) handed through GameFlow by the catalog/
# song-detail handoff (mirrors pending_difficulty). An empty/absent config falls
# back to the brand default (bars + brand palette) exactly as before — the host
# already mounted that on _ready, and VisualizerRuntimeConfig.from_song({}) also
# resolves to it — so the fixture/direct-launch path has no regression. The host
# keeps the audio-authoritative Conductor clock as the only timing source.
func _apply_visualizer_config() -> void:
	if _viz_host == null:
		return
	var song_config: Dictionary = {}
	if typeof(GameFlow.pending_visualizer) == TYPE_DICTIONARY:
		song_config = GameFlow.pending_visualizer
	_viz_host.set_from_song(song_config, VisualizerSettings.load_shared())

func _instance_scene(path: String) -> Control:
	var packed := load(path) as PackedScene
	if packed == null:
		push_warning("GameScene: could not load scene %s" % path)
		return null
	return packed.instantiate() as Control

# ===========================================================================
# Difficulty select (SPEC §4)
# ===========================================================================
func _build_select_overlay() -> void:
	_select_overlay = Control.new()
	_select_overlay.name = "DifficultySelect"
	_select_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_select_overlay)

	var dim := ColorRect.new()
	dim.color = Color(C_BG.r, C_BG.g, C_BG.b, 0.92)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_select_overlay.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_select_overlay.add_child(center)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 36)
	center.add_child(col)

	col.add_child(_big_label("song.money", 64, C_CYAN))
	col.add_child(_big_label("CHOOSE DIFFICULTY", 34, C_MUTED))
	col.add_child(_difficulty_button("Easy", Difficulty.EASY, C_CYAN))
	col.add_child(_difficulty_button("Medium", Difficulty.MEDIUM, C_VIOLET))
	col.add_child(_difficulty_button("Hard", Difficulty.HARD, C_MAGENTA))

func _difficulty_button(text: String, difficulty: String, color: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(420, 110)
	b.add_theme_font_size_override("font_size", 40)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color.r, color.g, color.b, 0.16)
	sb.border_color = color
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(22)
	sb.set_content_margin_all(16)
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate() as StyleBoxFlat
	hover.bg_color = Color(color.r, color.g, color.b, 0.3)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.add_theme_color_override("font_color", color)
	b.pressed.connect(func(): play(difficulty))
	return b

func _show_select(show_it: bool) -> void:
	if _select_overlay != null:
		_select_overlay.visible = show_it

# ===========================================================================
# Loop wiring (the integration this scene owns)
# ===========================================================================
func _wire_signals() -> void:
	# input → judge
	if _lane_input != null:
		_lane_input.lane_pressed.connect(_on_lane_pressed)
	# judge → score (via the SignalBus hub so there is exactly one application path)
	SignalBus.note_judged.connect(_on_note_judged)
	SignalBus.note_missed.connect(_on_note_missed)
	# → results
	GameFlow.song_complete.connect(_on_song_complete)

func _on_lane_pressed(lane: int, event_time_ms: float) -> void:
	# Phase-4 (SPEC §16) ranked input recording — additive, observation-only: record
	# the raw tap (lane + the Conductor-stamped time) BEFORE judging. This never
	# alters gameplay (GameFlow.record_tap is a no-op unless a recording is armed),
	# and it is the exact (lane, time) the Judge sees, so the server can recompute
	# the ranked score from the identical timeline.
	GameFlow.record_tap(lane, event_time_ms)
	# A tap: hand the lane + the Conductor-stamped input time to the Judge. The
	# Judge resolves it to a note + judgment and emits note_judged (SPEC §4/§5).
	Judge.judge_hit(lane, event_time_ms)

func _on_note_judged(_lane: int, judgment: int, _delta_ms: float, _note_index: int) -> void:
	ScoreKeeper.apply(judgment)
	# Drive the "doing well" background glow on a clean hit (any non-miss judgment).
	if _perf_fx != null and judgment != JudgmentWindows.Judgment.MISS:
		_perf_fx.register_hit(ScoreKeeper.combo)

func _on_note_missed(_lane: int, _note_index: int) -> void:
	ScoreKeeper.apply(JudgmentWindows.Judgment.MISS)
	# Red staticky glitch on a miss (visual only).
	if _perf_fx != null:
		_perf_fx.register_miss()

func _process(_delta: float) -> void:
	# Auto-miss expiry runs on the authoritative clock (SPEC §5), never frame
	# delta. Only while actually playing (frozen during pause/countdown).
	if _active and Conductor.is_playing and not Conductor.is_paused:
		Judge.process_time(Conductor.song_time_ms())

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		if GameFlow.play_state == GameFlow.PlayState.PLAYING:
			GameFlow.pause()
		elif GameFlow.play_state == GameFlow.PlayState.PAUSED:
			GameFlow.resume()

# ===========================================================================
# Start / results
# ===========================================================================

# Loads the bundled fixture chart for `difficulty` + the fixture audio and starts
# the gameplay loop through GameFlow (count-in → play → complete). Public so a
# headless/preview launcher can start a song without the select overlay.
func play(difficulty: String) -> bool:
	if not Difficulty.is_valid(difficulty):
		push_warning("GameScene.play: invalid difficulty '%s'" % difficulty)
		return false
	# Load the picked catalog song if its assets are cached locally (World Tour
	# gigs + song-select set GameFlow.pending_song_id); otherwise fall back to the
	# bundled fixture at the same (already difficulty-scaled) difficulty so the
	# loop never dead-ends while a song's audio is still downloading / not live.
	var loaded := false
	if GameFlow.pending_song_id != "":
		loaded = _load_song(GameFlow.pending_song_id, difficulty)
	if not loaded:
		loaded = _load_fixture(difficulty)
	if not loaded:
		return false
	# One-shot clip: the board's "play-song" launches (Play Music + card replays)
	# ask for a 60s slice via GameFlow.pending_clip_ms; full-track launches leave it
	# 0. Consume + reset so it never leaks into the next launch, then trim the chart
	# (the Conductor ends the song at the clipped audio_duration_ms).
	var clip_ms := GameFlow.pending_clip_ms
	GameFlow.pending_clip_ms = 0
	if clip_ms > 0 and _chart != null:
		_chart = _chart.clipped(clip_ms)
	# Feed the visualizer host the current song's artist-selected VisualizerConfig
	# (SPEC §7), now that the song is known. Clamped by the player's shared settings.
	_apply_visualizer_config()
	_show_select(false)
	if _results != null and is_instance_valid(_results):
		_results.queue_free()
		_results = null
	_active = true
	# Adaptive difficulty (SPEC §9; docs/design/world-tour-meta.md §3.8): apply the
	# player's casual assist tier + arm the in-song struggle director before the
	# song starts. Ranked scores are RECOMPUTED server-side, so client window
	# leniency can never affect leaderboards — this only eases on-device feel.
	var _acc_store := AccessibilityStore.new()
	GameFlow.pending_assist_level = _acc_store.resolved_assist_level()
	GameFlow.pending_dynamic_assist = _acc_store.assist_pref == AccessibilityStore.ASSIST_ADAPTIVE
	GameFlow.start_song(_chart, _audio)
	# Phase-4 (SPEC §16): open the ranked session for this attempt. start_song has
	# already entered COUNTDOWN, which armed GameFlow.recorder, so this layers the
	# server session onto the armed recording. Fire-and-forget (await inside): ranked
	# is additive — a failed/offline open degrades to UNRANKED and the Phase-2 play
	# loop is never blocked or altered.
	_open_ranked_attempt()
	return true

# ===========================================================================
# Phase-4 ranked coordination (additive; SPEC §16)
# ===========================================================================

# The ranked coordinator, created on demand. Injectable for headless tests.
func ranked_client() -> RankedSessionClient:
	if _ranked == null:
		_ranked = RankedSessionClient.new()
	return _ranked

func set_ranked_client(client: RankedSessionClient) -> void:
	_ranked = client

# Open + bind the ranked session for the current attempt (never throws; a failure
# proceeds UNRANKED). The recorder was armed by GameFlow on COUNTDOWN.
func _open_ranked_attempt() -> void:
	if _chart == null:
		return
	await ranked_client().start(_chart.song_id, _chart.difficulty, _chart.chart_version, _chart, GameFlow.recorder)

# Submit the recorded stream for a finished RANKED attempt and render the
# AUTHORITATIVE server placement on the results screen. No-op for a casual/offline
# attempt (the local result the results screen already shows stands); a failed
# submit is queued for retry by the coordinator (write-before-send).
func _submit_ranked_attempt() -> void:
	if not ranked_client().is_ranked():
		return
	var result = await ranked_client().complete(GameFlow.recorder, GameFlow.last_results)
	if result == null:
		return  # deferred (offline) — queued + retried; local result still shown.
	# World-Tour gig (Phase C): a ranked result carries the authoritative
	# submission id the board needs to resolve the gig server-side.
	if GameFlow.is_tour_gig_active() and result.submission_id != "":
		GameFlow.mark_tour_gig_played(result.submission_id)
	if _results != null and is_instance_valid(_results) and _results.has_method("show_ranked_placement"):
		var title := ""
		if _results.data != null:
			title = _results.data.song_title
		_results.show_ranked_placement(result, title)

func _load_fixture(difficulty: String) -> bool:
	var chart_path := "%s/fixture_%s.json" % [FIXTURE_DIR, difficulty]
	var result := ChartLoader.load_from_file(chart_path)
	if not result.ok:
		push_warning("GameScene: fixture chart invalid (%s): %s" % [chart_path, result.error])
		return false
	_chart = result.chart
	_audio = load(FIXTURE_AUDIO) as AudioStream
	if _audio == null:
		push_warning("GameScene: fixture audio missing: %s" % FIXTURE_AUDIO)
		return false
	return true

# Stream a catalog song's assets into the cache if not already present. Driven by
# SongDownloader against the configured asset origin (CDN / R2 in prod, a static
# origin in dev). Never throws and never blocks the loop: a miss/offline/failure
# just leaves the cache empty so play() falls back to the fixture. Injectable for
# headless tests via set_song_downloader().
var _downloader: SongDownloader = null

func set_song_downloader(dl: SongDownloader) -> void:
	_downloader = dl

func _ensure_song_streamed(song_id: String, difficulty: String) -> void:
	if song_id == "" or not Difficulty.is_valid(difficulty):
		return
	# Already cached? Nothing to do (keeps tests that pre-stage the cache offline).
	var paths := song_cache_paths(song_id, difficulty)
	if FileAccess.file_exists(paths["chart"]) and FileAccess.file_exists(paths["audio"]):
		return
	# Offline mode never streams (fixtures only).
	if Api.is_offline():
		return
	var cfg := Api.config()
	var endpoint := cfg.asset_url_endpoint
	var base := cfg.effective_asset_base()
	# Nothing to stream from: no presign endpoint and no (non-res://) origin.
	if endpoint == "" and (base == "" or base.begins_with("res://")):
		return
	var dl := _downloader
	var owned := false
	if dl == null:
		dl = SongDownloader.new()
		dl.asset_base = base
		dl.url_endpoint = endpoint
		dl.url_token = cfg.asset_url_token
		dl.timeout_seconds = cfg.timeout_seconds
		add_child(dl)
		owned = true
	var res: Dictionary = await dl.ensure(song_id, [difficulty])
	if owned:
		dl.queue_free()
	if not res.get("ok", false):
		push_warning("SongDownloader: %s (%s/%s) — using fixture" % [res.get("error", "?"), song_id, difficulty])

# A player-downloaded song's cached assets, by convention. SongDownloader (streamed
# from the asset origin) writes a chart per difficulty + one audio file under this
# directory; until a song is cached these simply don't exist and the caller falls
# back to the fixture.
const SONG_CACHE_DIR := "user://songs"

static func song_cache_paths(song_id: String, difficulty: String) -> Dictionary:
	var base := "%s/%s" % [SONG_CACHE_DIR, song_id]
	return {
		"chart": "%s/%s.json" % [base, difficulty],
		"audio": "%s/audio.ogg" % base,
	}

# Load a cached catalog song's chart + audio. Returns false (→ fixture fallback)
# when the song isn't cached or its assets are unreadable — never throws.
func _load_song(song_id: String, difficulty: String) -> bool:
	if song_id == "":
		return false
	var paths := song_cache_paths(song_id, difficulty)
	if not FileAccess.file_exists(paths["chart"]):
		return false
	var result := ChartLoader.load_from_file(paths["chart"])
	if not result.ok:
		push_warning("GameScene: cached chart invalid (%s): %s" % [paths["chart"], result.error])
		return false
	var audio := _load_ogg_file(paths["audio"])
	if audio == null:
		return false
	_chart = result.chart
	_audio = audio
	return true

# Load an .ogg from a runtime (user://) path. res:// imports use load(); a
# downloaded file needs the runtime loader (Godot 4.3+).
func _load_ogg_file(path: String) -> AudioStream:
	if not FileAccess.file_exists(path):
		return null
	# Static runtime loader (Godot 4.3+); reads a downloaded .ogg off user://.
	return AudioStreamOggVorbis.load_from_file(path)

func _on_song_complete(_summary: Dictionary) -> void:
	_active = false
	# Adaptive difficulty (SPEC §9): fold this attempt into the rolling skill
	# estimate so future casual play self-tunes. ScoreKeeper.accuracy is 0..1.
	var _skill_store := AccessibilityStore.new()
	_skill_store.record_attempt(ScoreKeeper.accuracy * 100.0, ScoreKeeper.is_full_combo(), ScoreKeeper.grade())
	_skill_store.commit()
	# World-Tour gig (Phase C): mark the gig played so the board resolves it on
	# return. submission_id is filled below if the ranked submit yields one
	# (offline/unranked stays "" and the server/offline resolver handles it).
	if GameFlow.is_tour_gig_active():
		GameFlow.mark_tour_gig_played("")
	# Snapshot the finished attempt for the results screen (SPEC §4). ResultsData
	# reads ScoreKeeper's public surface + the active chart.
	var meta := {"song_title": "Fixture Track", "song_artist": "song.money"}
	var data := ResultsData.from_source(ScoreKeeper, _chart, meta)
	var ResultsScreen := load("res://scripts/results/results_screen.gd")
	ResultsScreen.pending = data
	_results = _instance_scene("res://scenes/results/results_screen.tscn")
	if _results != null:
		add_child(_results)
		if _results.has_signal("retry_requested"):
			_results.retry_requested.connect(_on_retry)
		if _results.has_signal("continue_requested"):
			_results.continue_requested.connect(_on_continue)
	# Phase-4 (SPEC §16): submit the recorded ranked stream and surface the
	# authoritative server placement on the results screen. Additive — the local
	# results above are already shown, so an unranked/offline attempt is unaffected.
	_submit_ranked_attempt()

func _on_retry(_data) -> void:
	if _chart != null:
		if _results != null and is_instance_valid(_results):
			_results.queue_free()
			_results = null
		_active = true
		GameFlow.restart()

func _on_continue(_data) -> void:
	if _results != null and is_instance_valid(_results):
		_results.queue_free()
		_results = null
	# Return to the song-select screen. When navigation is armed (the real game)
	# GameFlow swaps this gameplay scene out for song_select.tscn; otherwise
	# (direct/preview launch) fall back to this scene's own select overlay so the
	# loop never dead-ends.
	GameFlow.pending_difficulty = ""
	GameFlow.pending_visualizer = {}
	# World-Tour gig (Phase C/G): a gig returns to the board, or to the Social
	# screen for a challenge "race" (return_to), which resolves it + shows the
	# result. pending_tour_gig stays set so that screen can resolve it on entry.
	if GameFlow.is_tour_gig_active():
		var back: int = int(GameFlow.pending_tour_gig.get("return_to", GameFlow.State.WORLD_BOARD))
		GameFlow.to_state(back)
		return
	GameFlow.to_state(GameFlow.State.WORLD_BOARD)
	if not GameFlow.is_navigation_enabled():
		_show_select(true)

# ===========================================================================
# helpers
# ===========================================================================
func _big_label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l
