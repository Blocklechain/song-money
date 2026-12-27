# Playfield — the four-lane note playfield for portrait mobile (SPEC §4).
#
# Composition seam (SPEC §22): this scene renders notes and the lane layout ONLY.
# It does not own the clock, input, judgment, or scoring — those are the
# Conductor / Judge / ScoreKeeper subsystems. GameFlow composes this scene into
# the PLAYING screen and the authoritative timeline drives it:
#
#   * chart/time source : `Conductor` (SPEC §5) — the music clock. The playfield
#                         reads `Conductor.song_time_ms()` each frame and NEVER
#                         uses frame delta as a timeline. Delta is used only to
#                         interpolate nothing — positions are a pure function of
#                         song time, so there is no drift of its own to add.
#   * what to show       : `NoteSpawner` (pure logic) turns song time into
#                         spawn events + approach progress.
#   * when to remove     : `SignalBus.note_judged` / `note_missed` (emitted by
#                         Judge) recycle the matching note with hit/miss feedback.
#
# To start a song, a composer either lets `SignalBus.song_started(chart)` fire
# (the normal path, emitted by the Conductor) or calls `play(chart)` directly.
#
# Visual offset (SPEC §5): the Conductor's `song_time_ms()` is already audio- and
# latency-compensated for JUDGMENT. For what the player SEES, the playfield adds
# `CalibrationStore.visual_offset_ms()` on top, so notes can be nudged to line up
# with the audio without touching the judgment timeline. Judgment stays on the
# Conductor's clock; only the rendering is offset.
class_name Playfield
extends Control

# --- Layout (design space 1080x1920, portrait; project.godot stretch=expand) ---
const DESIGN_W := 1080.0
const DESIGN_H := 1920.0
const LANE_COUNT := 4
# Lanes are centred with a small outer margin.
const LANE_AREA_W := 1000.0
const LANE_MARGIN := (DESIGN_W - LANE_AREA_W) * 0.5
const LANE_W := LANE_AREA_W / float(LANE_COUNT)
# Judgment line sits in the lower third with room for the hit effect below it.
const JUDGE_Y := 1500.0
# Notes enter just above the visible top edge.
const SPAWN_Y := -90.0
const NOTE_H := 46.0
const NOTE_W := LANE_W * 0.78
# Recycle a note this far (in approach units) past the judgment line if no
# judge/miss signal ever arrives — a safety net so nodes never leak when the
# playfield is composed without a Judge.
const CLEANUP_PROGRESS := 1.35

# Electric palette, per lane (SPEC §3: violet / cyan / magenta / warm amber).
const LANE_COLORS := [
	Color("8b5cf6"), # violet
	Color("22d3ee"), # cyan
	Color("ec4899"), # magenta
	Color("f59e0b"), # amber
]

# Optional standalone preview: load a bundled fixture chart on _ready so the
# scene can be opened on its own. It still only animates once a real Conductor
# drives `song_time_ms()`; we never fabricate a clock here.
@export var autoload_fixture: bool = false
@export_file("*.json") var fixture_chart_path: String = ""

var _spawner: NoteSpawner = NoteSpawner.new()
var _chart: Chart = null
var _running: bool = false
# note_index -> NoteView currently on screen.
var _views: Dictionary = {}

var _notes_layer: Node2D
var _lane_flash: Array[ColorRect] = []
var _judge_line: ColorRect

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_layout()
	_connect_signals()
	if autoload_fixture and fixture_chart_path != "":
		_load_fixture()

# --- Composition API --------------------------------------------------------

# Arms the playfield for `chart` and begins following the Conductor clock. The
# caller is responsible for actually starting audio on the Conductor; this only
# wires the visual schedule.
func play(chart: Chart) -> void:
	_chart = chart
	_spawner.setup(chart, _note_speed())
	_clear_notes()
	_running = true

# Stops following the clock and clears notes (does not touch the Conductor).
func stop() -> void:
	_running = false
	_clear_notes()

# --- Frame update -----------------------------------------------------------

func _process(_delta: float) -> void:
	if not _running or _chart == null:
		return
	# The Conductor is the single source of time (SPEC §5). While paused it keeps
	# the clock frozen, so notes naturally hold position with no special-casing.
	if not Conductor.is_playing:
		return
	var vt := Conductor.song_time_ms() + _visual_offset()
	for index in _spawner.poll_spawns(vt):
		_spawn_view(index)
	_update_positions(vt)

func _update_positions(vt: float) -> void:
	var to_recycle: Array = []
	for index in _views:
		var view: NoteView = _views[index]
		if not is_instance_valid(view):
			to_recycle.append(index)
			continue
		var progress := _spawner.progress_for(index, vt)
		view.position = Vector2(_lane_center_x(view.lane), lerpf(SPAWN_Y, JUDGE_Y, progress))
		# Safety-net recycle for notes that slid well past the line unhandled
		# (e.g. no Judge composed in). Active views only — a judged/missed view is
		# already running its own recycle animation.
		if progress > CLEANUP_PROGRESS and view.is_active():
			view.queue_free()
			to_recycle.append(index)
	for index in to_recycle:
		_views.erase(index)

# --- Spawning / recycling ---------------------------------------------------

func _spawn_view(index: int) -> void:
	if _views.has(index):
		return
	var note := _spawner.note_at(index)
	var view := NoteView.new()
	_notes_layer.add_child(view)
	view.setup(index, note.lane, NOTE_W, LANE_COLORS[note.lane % LANE_COLORS.size()], NOTE_H)
	view.position = Vector2(_lane_center_x(note.lane), SPAWN_Y)
	_views[index] = view

func _clear_notes() -> void:
	for index in _views:
		var view = _views[index]
		if is_instance_valid(view):
			view.queue_free()
	_views.clear()

# --- SignalBus wiring (Judge / Conductor transport) -------------------------

func _connect_signals() -> void:
	SignalBus.song_started.connect(_on_song_started)
	SignalBus.song_finished.connect(_on_song_finished)
	SignalBus.note_judged.connect(_on_note_judged)
	SignalBus.note_missed.connect(_on_note_missed)
	SignalBus.song_restarted.connect(_on_song_restarted)
	SignalBus.song_seeked.connect(_on_song_seeked)
	SignalBus.calibration_changed.connect(_on_calibration_changed)

func _on_song_started(chart: Chart) -> void:
	play(chart)

func _on_song_finished(_chart: Chart) -> void:
	_running = false

func _on_note_judged(_lane: int, judgment: int, _delta_ms: float, note_index: int) -> void:
	if _views.has(note_index):
		var view: NoteView = _views[note_index]
		if is_instance_valid(view):
			view.play_judged(judgment)
		_views.erase(note_index)
	_flash_lane(_lane, LANE_COLORS[_lane % LANE_COLORS.size()])

func _on_note_missed(lane: int, note_index: int) -> void:
	if _views.has(note_index):
		var view: NoteView = _views[note_index]
		if is_instance_valid(view):
			view.play_missed()
		_views.erase(note_index)
	_flash_lane(lane, Color(0.6, 0.15, 0.2))

func _on_song_restarted() -> void:
	_spawner.reset()
	_clear_notes()

func _on_song_seeked(song_time_ms: float) -> void:
	# Re-derive the schedule at the sought time, including the visual offset the
	# renderer applies, then drop stale views so the next frame re-populates.
	_spawner.resync(song_time_ms + _visual_offset())
	_clear_notes()

func _on_calibration_changed(_config: GameConfig) -> void:
	# A live note-speed change rescales the approach window without disturbing the
	# notes already scheduled.
	_spawner.set_note_speed(_note_speed())

# --- Layout construction (built in code for deterministic composition) ------

func _build_layout() -> void:
	# Dim lane backdrop so bright notes stay readable even if a visualizer draws
	# behind this scene (SPEC §2). Kept translucent so the visualizer still shows.
	# NOTE: every ColorRect here is purely decorative and MUST NOT eat input.
	# ColorRect (a Control) defaults to mouse_filter=STOP, which would consume
	# touches over the lanes before LaneInput's _unhandled_input ever runs — the
	# "taps don't work" bug. An IGNORE on the playfield root does NOT propagate to
	# children, so each visual node sets IGNORE explicitly.
	var panel := ColorRect.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.color = Color(0.03, 0.03, 0.07, 0.55)
	panel.position = Vector2(LANE_MARGIN, 0)
	panel.size = Vector2(LANE_AREA_W, DESIGN_H)
	add_child(panel)

	# Per-lane subtle columns + separators.
	for i in LANE_COUNT:
		var col := ColorRect.new()
		col.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var tint: Color = LANE_COLORS[i]
		col.color = Color(tint.r, tint.g, tint.b, 0.05)
		col.position = Vector2(_lane_left_x(i), 0)
		col.size = Vector2(LANE_W, DESIGN_H)
		add_child(col)
	for i in range(LANE_COUNT + 1):
		var sep := ColorRect.new()
		sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sep.color = Color(1, 1, 1, 0.10)
		sep.position = Vector2(LANE_MARGIN + LANE_W * i - 1.0, 0)
		sep.size = Vector2(2.0, DESIGN_H)
		add_child(sep)

	# Per-lane hit-flash strips sitting at the judgment line (pulse on judge/miss).
	_lane_flash.clear()
	for i in LANE_COUNT:
		var flash := ColorRect.new()
		flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		flash.color = LANE_COLORS[i]
		flash.modulate = Color(1, 1, 1, 0.0)
		flash.position = Vector2(_lane_left_x(i) + 4.0, JUDGE_Y - 70.0)
		flash.size = Vector2(LANE_W - 8.0, 140.0)
		add_child(flash)
		_lane_flash.append(flash)

	# Soft glow behind the judgment line so it reads as a lit bar.
	var judge_glow := ColorRect.new()
	judge_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	judge_glow.color = Color(1, 1, 1, 0.12)
	judge_glow.position = Vector2(LANE_MARGIN, JUDGE_Y - 22.0)
	judge_glow.size = Vector2(LANE_AREA_W, 44.0)
	add_child(judge_glow)

	# The judgment line itself — a bright, unmistakable bar (SPEC §4 clear line).
	_judge_line = ColorRect.new()
	_judge_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_judge_line.color = Color(1, 1, 1, 0.92)
	_judge_line.position = Vector2(LANE_MARGIN, JUDGE_Y - 4.0)
	_judge_line.size = Vector2(LANE_AREA_W, 8.0)
	add_child(_judge_line)

	# Per-lane receptor rings at the judgment line — the targets the player aims
	# notes into. A big arcade-feel + readability win for a rhythm game.
	var receptors := ReceptorLayer.new()
	receptors.radius = NOTE_H * 0.62
	for i in LANE_COUNT:
		receptors.lanes.append({"pos": Vector2(_lane_center_x(i), JUDGE_Y), "color": LANE_COLORS[i]})
	add_child(receptors)
	receptors.queue_redraw()

	# Notes draw above everything else.
	_notes_layer = Node2D.new()
	add_child(_notes_layer)

func _flash_lane(lane: int, color: Color) -> void:
	if lane < 0 or lane >= _lane_flash.size():
		return
	var flash := _lane_flash[lane]
	flash.color = color
	flash.modulate.a = 0.0
	var tween := create_tween()
	tween.tween_property(flash, "modulate:a", 0.55, 0.04)
	tween.tween_property(flash, "modulate:a", 0.0, 0.22)

# --- geometry / config helpers ----------------------------------------------

func _lane_left_x(lane: int) -> float:
	return LANE_MARGIN + LANE_W * float(lane)

func _lane_center_x(lane: int) -> float:
	return LANE_MARGIN + LANE_W * (float(lane) + 0.5)

func _note_speed() -> float:
	var cs := get_node_or_null("/root/CalibrationStore")
	return cs.note_speed() if cs != null else 1.0

func _visual_offset() -> float:
	var cs := get_node_or_null("/root/CalibrationStore")
	return cs.visual_offset_ms() if cs != null else 0.0

# --- standalone preview -----------------------------------------------------

func _load_fixture() -> void:
	if not FileAccess.file_exists(fixture_chart_path):
		push_warning("Playfield: fixture chart not found: %s" % fixture_chart_path)
		return
	var result := ChartLoader.load_from_file(fixture_chart_path)
	if not result.ok:
		push_warning("Playfield: fixture chart invalid: %s" % result.error)
		return
	play(result.chart)

# --- receptor rings ---------------------------------------------------------

# A thin draw-only layer that paints a glowing target ring in each lane at the
# judgment line. Node2D (not Control) so it never participates in input routing.
class ReceptorLayer extends Node2D:
	var lanes: Array = []        # [{pos: Vector2, color: Color}]
	var radius: float = 28.0

	func _draw() -> void:
		for l in lanes:
			var pos: Vector2 = l["pos"]
			var col: Color = l["color"]
			# Faint filled core, a bold lane-tinted ring, and a soft outer halo.
			draw_circle(pos, radius, Color(col, 0.14))
			draw_arc(pos, radius, 0.0, TAU, 48, col, 4.0, true)
			draw_arc(pos, radius + 6.0, 0.0, TAU, 48, Color(col, 0.35), 2.0, true)
			draw_arc(pos, radius * 0.58, 0.0, TAU, 32, Color(1, 1, 1, 0.5), 2.0, true)
