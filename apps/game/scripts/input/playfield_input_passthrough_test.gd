# Regression: the playfield's decorative ColorRects (lane backdrop, columns,
# separators, hit-flashes, judge line) must NOT consume touch input. ColorRect
# defaults to mouse_filter=STOP, which swallows taps over the lanes before
# LaneInput's _unhandled_input can run ("taps don't work"). An IGNORE on the
# playfield root does not propagate to children, so each must set IGNORE itself.
extends TestBase

const PlayfieldScript := preload("res://scenes/gameplay/playfield.gd")

var _pf: Control = null

func after_each() -> void:
	if _pf != null and is_instance_valid(_pf):
		_pf.free()
		_pf = null

func test_no_playfield_control_eats_touch() -> void:
	_pf = PlayfieldScript.new()
	_pf._build_layout()
	var stops := _controls_that_stop(_pf)
	assert_true(stops.is_empty(),
		"every playfield visual must be MOUSE_FILTER_IGNORE; STOP found on: %s" % str(stops))

func _controls_that_stop(n: Node) -> Array:
	var bad: Array = []
	for c in n.get_children():
		if c is Control and c.mouse_filter == Control.MOUSE_FILTER_STOP:
			bad.append(c.get_class())
		bad.append_array(_controls_that_stop(c))
	return bad
