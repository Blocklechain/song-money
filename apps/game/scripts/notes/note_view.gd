# NoteView — the on-screen representation of one chart note (SPEC §2 brand/feel,
# §4 gameplay). A lightweight Node2D the Playfield instances per spawned note,
# positions every frame from NoteSpawner progress, and recycles on judge / miss.
#
# Readability is a hard requirement (SPEC §2): a note must always be clearly
# distinguishable from any decorative visualizer behind it. Each note is drawn as
# a bright, lane-tinted bar with a soft outer glow AND a solid dark outline, so it
# stays high-contrast over both dark and bright backgrounds. The dark rim is what
# guarantees contrast when the visualizer flares the same hue as the lane.
#
# No judgment or timing logic lives here — the view is told where to be and when
# it was hit/missed; it owns only its own appearance and recycle animation.
class_name NoteView
extends Node2D

enum State { ACTIVE, JUDGED, MISSED }

# Width/height in design pixels; set by the Playfield from the lane width.
var note_index: int = -1
var lane: int = 0

var _width: float = 190.0
var _height: float = 46.0
var _color: Color = Color.WHITE
var _state: int = State.ACTIVE

# Configure appearance. `width` is the drawn bar width (slightly narrower than
# the lane); `color` is the lane accent (SPEC §3 electric palette).
func setup(index: int, lane_index: int, width: float, color: Color, height: float = 46.0) -> void:
	note_index = index
	lane = lane_index
	_width = width
	_height = height
	_color = color
	_state = State.ACTIVE
	queue_redraw()

func is_active() -> bool:
	return _state == State.ACTIVE

func _draw() -> void:
	var half := Vector2(_width * 0.5, _height * 0.5)
	var body := Rect2(-half, Vector2(_width, _height))

	# Soft outer glow: a couple of translucent, slightly larger rects. Cheap and
	# renderer-agnostic (Phase 5 may replace with a shader).
	draw_rect(Rect2(body.position - Vector2(10, 10), body.size + Vector2(20, 20)), Color(_color, 0.12), true)
	draw_rect(Rect2(body.position - Vector2(5, 5), body.size + Vector2(10, 10)), Color(_color, 0.22), true)

	# Bright body.
	draw_rect(body, _color, true)
	# Glossy highlight band for a tactile, arcade feel (SPEC §2).
	var gloss := Rect2(body.position + Vector2(0, _height * 0.14), Vector2(_width, _height * 0.30))
	draw_rect(gloss, Color(1, 1, 1, 0.45), true)
	# Solid dark outline — the contrast guarantee against any background.
	draw_rect(body, Color(0.02, 0.02, 0.06, 0.95), false, 3.0)

# Plays a satisfying hit pop (SPEC §2 note-hit animation) then recycles.
func play_judged(_judgment: int = 0) -> void:
	if _state != State.ACTIVE:
		return
	_state = State.JUDGED
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(self, "scale", Vector2(1.45, 1.45), 0.11).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(self, "modulate:a", 0.0, 0.11)
	tween.finished.connect(queue_free)

# Plays a muted miss (dim + sink) then recycles (SPEC §4 distinct feedback).
func play_missed() -> void:
	if _state != State.ACTIVE:
		return
	_state = State.MISSED
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(self, "modulate", Color(0.5, 0.5, 0.55, 0.0), 0.22)
	tween.tween_property(self, "position:y", position.y + 60.0, 0.22)
	tween.finished.connect(queue_free)
