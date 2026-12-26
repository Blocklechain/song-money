# LaneInput — multitouch + keyboard lane input for the four-lane tap game
# (SPEC §4: "four lanes ... multitouch"; SPEC §5: input timestamps).
#
# A reusable node the gameplay scene drops into the play field. It translates raw
# device input into lane "hits" and emits them with the song-time at which the
# input occurred, so the Judge can be fed an accurate, calibration-compensated
# timestamp (SPEC §5). It does NOT judge or render — it is the input seam only;
# the gameplay scene connects `lane_pressed` -> `Judge.judge_hit(lane, time_ms)`.
#
# Input sources mapped to the same lane hits:
#   * Multitouch: each finger (InputEventScreenTouch, by `index`) is mapped to a
#     lane by the x position of the touch inside `field_rect`. Multiple fingers
#     down at once produce multiple independent lane hits (SPEC §4 multitouch /
#     simultaneous notes).
#   * Keyboard: the `lane_0`..`lane_3` input actions (D/F/J/K on desktop dev,
#     ARCHITECTURE.md § Input map) each map to their lane.
#
# TESTABILITY (SPEC §23): the position->lane mapping (`lane_for_position`) and the
# event translation (`handle_input_event`) are pure and driveable headlessly with
# synthetic events / an injected time source — no viewport or audio required.
#
# This has a `class_name` (it is NOT an autoload — the gameplay scene instances
# it), unlike the autoload singletons.
class_name LaneInput
extends Node

# A lane was pressed (a tap, or the start of a hold). `event_time_ms` is the
# song-time captured at the moment of input (SPEC §5 input timestamps).
signal lane_pressed(lane: int, event_time_ms: float)
# A lane's finger/key was released (used by holds in a later phase; harmless for
# taps). `event_time_ms` is the song-time at release.
signal lane_released(lane: int, event_time_ms: float)

# Number of lanes (fixed four-lane layout, SPEC §4). Kept a var so a test can
# shrink/grow the field; gameplay leaves it at the chart's lane count.
@export var lane_count: int = Chart.LANE_COUNT

# The touch region split into `lane_count` equal vertical columns. Defaults to
# the 1080x1920 design resolution; overwritten from the live viewport in `_ready`
# when `auto_field_from_viewport` is true.
@export var field_rect: Rect2 = Rect2(0, 0, 1080, 1920)
@export var auto_field_from_viewport: bool = true

# Keyboard pseudo-finger indices live below 0 so they never collide with real
# touch indices (which are >= 0). Lane L's key uses index (KEY_INDEX_BASE - L).
const KEY_INDEX_BASE := -1

# Optional time source override. When unset, `_current_time_ms()` falls back to
# the Conductor autoload (its authoritative, calibration-compensated clock).
# Tests inject a Callable returning a fixed/synthetic song time.
var time_source: Callable = Callable()

# Active presses: finger/key index -> lane, so a release maps back to its lane
# even after the finger has slid to another column.
var _active: Dictionary = {}

func _ready() -> void:
	if auto_field_from_viewport and is_inside_tree():
		var vp := get_viewport()
		if vp != null:
			field_rect = vp.get_visible_rect()
	set_process_unhandled_input(true)

# ============================================================================
# Pure mapping / translation (headless-testable)
# ============================================================================

# Maps a screen position to a lane index, or -1 if the position is outside the
# field. Lanes are equal-width columns across `field_rect` left-to-right.
func lane_for_position(pos: Vector2) -> int:
	if lane_count <= 0:
		return -1
	if not field_rect.has_point(pos):
		return -1
	var lane_w := field_rect.size.x / float(lane_count)
	if lane_w <= 0.0:
		return -1
	var lane := int(floor((pos.x - field_rect.position.x) / lane_w))
	return clampi(lane, 0, lane_count - 1)

# Translates one raw InputEvent into lane press/release signals, stamping it with
# `time_ms`. Taps only: screen drags are ignored in Phase 2 (holds come later).
func handle_input_event(event: InputEvent, time_ms: float) -> void:
	if event is InputEventScreenTouch:
		var lane := lane_for_position(event.position)
		if lane < 0:
			return
		if event.pressed:
			_press(event.index, lane, time_ms)
		else:
			_release(event.index, time_ms)
		return
	if event is InputEventScreenDrag:
		return
	# Keyboard / action fallback for desktop dev.
	for l in range(lane_count):
		var action := "lane_%d" % l
		if event.is_action_pressed(action):
			_press(KEY_INDEX_BASE - l, l, time_ms)
		elif event.is_action_released(action):
			_release(KEY_INDEX_BASE - l, time_ms)

# ============================================================================
# Engine input path
# ============================================================================

func _unhandled_input(event: InputEvent) -> void:
	handle_input_event(event, _current_time_ms())

# ============================================================================
# internals
# ============================================================================

# Registers a press for `index` on `lane`. Ignores repeats for an index already
# held (keyboard auto-repeat / duplicate touch-down).
func _press(index: int, lane: int, time_ms: float) -> void:
	if _active.has(index):
		return
	_active[index] = lane
	lane_pressed.emit(lane, time_ms)

# Registers a release for `index`, emitting on the lane it was pressed on.
func _release(index: int, time_ms: float) -> void:
	if not _active.has(index):
		return
	var lane: int = _active[index]
	_active.erase(index)
	lane_released.emit(lane, time_ms)

# The song-time to stamp inputs with: the injected source, else the Conductor's
# authoritative clock, else 0 when neither is available.
func _current_time_ms() -> float:
	if time_source.is_valid():
		return float(time_source.call())
	if is_inside_tree():
		var c := get_node_or_null("/root/Conductor")
		if c != null and c.has_method("song_time_ms"):
			return float(c.song_time_ms())
	return 0.0
