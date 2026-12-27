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
	var radius := _height * 0.44   # near-pill rounding

	# Layered soft glow — a few expanding rounded halos, additive-feeling, so a note
	# reads as a glowing energy bar. Still renderer-agnostic (pure _draw).
	for layer in [[16.0, 0.08], [10.0, 0.13], [5.0, 0.22]]:
		var pad: float = layer[0]
		var a: float = layer[1]
		var grown := Rect2(body.position - Vector2(pad, pad), body.size + Vector2(pad * 2.0, pad * 2.0))
		draw_colored_polygon(_round_rect_points(grown, radius + pad), Color(_color, a))

	# Body with a vertical gradient — lighter at the top, saturated at the bottom —
	# drawn as a per-vertex-coloured rounded polygon.
	var pts := _round_rect_points(body, radius)
	var top_col := _color.lightened(0.45)
	var bot_col := _color.darkened(0.12)
	var cols := PackedColorArray()
	var top_y := body.position.y
	for p in pts:
		cols.append(top_col.lerp(bot_col, clampf((p.y - top_y) / _height, 0.0, 1.0)))
	draw_polygon(pts, cols)

	# Glossy highlight band near the top for a tactile, arcade feel (SPEC §2).
	var gloss := Rect2(body.position + Vector2(_width * 0.08, _height * 0.12),
		Vector2(_width * 0.84, _height * 0.26))
	draw_colored_polygon(_round_rect_points(gloss, gloss.size.y * 0.5), Color(1, 1, 1, 0.5))

	# Bright leading edge along the bottom (the edge that meets the judgment line).
	var edge_y := body.position.y + _height - 3.0
	draw_line(Vector2(body.position.x + radius, edge_y),
		Vector2(body.position.x + _width - radius, edge_y), _color.lightened(0.6), 3.0)

	# Solid dark outline — the contrast guarantee against any background.
	var outline := _round_rect_points(body, radius)
	outline.append(outline[0])
	draw_polyline(outline, Color(0.02, 0.02, 0.06, 0.95), 3.0, true)

# A closed rounded-rectangle point ring (corner arcs tessellated) for _draw fills
# and outlines. Radius is clamped so it never exceeds half the shorter side.
func _round_rect_points(rect: Rect2, radius: float) -> PackedVector2Array:
	var r := minf(radius, minf(rect.size.x, rect.size.y) * 0.5)
	var pts := PackedVector2Array()
	var seg := 4
	var corners := [
		[Vector2(rect.position.x + rect.size.x - r, rect.position.y + r), -PI * 0.5, 0.0],
		[Vector2(rect.position.x + rect.size.x - r, rect.position.y + rect.size.y - r), 0.0, PI * 0.5],
		[Vector2(rect.position.x + r, rect.position.y + rect.size.y - r), PI * 0.5, PI],
		[Vector2(rect.position.x + r, rect.position.y + r), PI, PI * 1.5],
	]
	for c in corners:
		var centre: Vector2 = c[0]
		var a0: float = c[1]
		var a1: float = c[2]
		for i in range(seg + 1):
			var a := lerpf(a0, a1, float(i) / float(seg))
			pts.append(centre + Vector2(cos(a), sin(a)) * r)
	return pts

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
