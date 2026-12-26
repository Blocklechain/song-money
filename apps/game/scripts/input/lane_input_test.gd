# lane_input_test.gd — the multitouch/keyboard lane mapping and event
# translation are pure and tested headlessly with synthetic events, no viewport
# or renderer (SPEC §23). Covers: position->lane columns + boundaries, outside
# the field, simultaneous multi-finger hits, per-finger release mapping,
# keyboard-action mapping, and input-timestamp passthrough (SPEC §5).
extends TestBase

const LaneInputScript := preload("res://scripts/input/lane_input.gd")

# A LaneInput with a known 4-column field (1000 wide => 250px per lane), with the
# viewport auto-field disabled so the geometry is deterministic headlessly.
func _make() -> LaneInput:
	var li := LaneInputScript.new()
	li.auto_field_from_viewport = false
	li.lane_count = 4
	li.field_rect = Rect2(0, 0, 1000, 2000)
	return li

func _touch(index: int, pressed: bool, pos: Vector2) -> InputEventScreenTouch:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.pressed = pressed
	e.position = pos
	return e

# --- position -> lane mapping ----------------------------------------------

func test_each_column_maps_to_its_lane() -> void:
	var li := _make()
	assert_eq(li.lane_for_position(Vector2(125, 100)), 0)
	assert_eq(li.lane_for_position(Vector2(375, 100)), 1)
	assert_eq(li.lane_for_position(Vector2(625, 100)), 2)
	assert_eq(li.lane_for_position(Vector2(875, 100)), 3)

func test_column_boundaries() -> void:
	var li := _make()
	# 250px columns: [0,250)->0, [250,500)->1, ...
	assert_eq(li.lane_for_position(Vector2(249, 10)), 0)
	assert_eq(li.lane_for_position(Vector2(250, 10)), 1)
	assert_eq(li.lane_for_position(Vector2(999, 10)), 3)

func test_outside_field_is_minus_one() -> void:
	var li := _make()
	assert_eq(li.lane_for_position(Vector2(-1, 10)), -1)
	assert_eq(li.lane_for_position(Vector2(1001, 10)), -1)
	assert_eq(li.lane_for_position(Vector2(100, -5)), -1, "above the field")
	assert_eq(li.lane_for_position(Vector2(100, 2500)), -1, "below the field")

# --- single touch ----------------------------------------------------------

func test_touch_press_emits_lane_pressed_with_time() -> void:
	var li := _make()
	var seen: Array = []
	li.lane_pressed.connect(func(lane, t): seen.append([lane, t]))
	li.handle_input_event(_touch(0, true, Vector2(375, 100)), 1234.5)
	assert_eq(seen.size(), 1)
	assert_eq(seen[0][0], 1)
	assert_almost_eq(seen[0][1], 1234.5)

func test_touch_outside_field_emits_nothing() -> void:
	var li := _make()
	var seen: Array = []
	li.lane_pressed.connect(func(_l, _t): seen.append(true))
	li.handle_input_event(_touch(0, true, Vector2(2000, 100)), 0.0)
	assert_eq(seen.size(), 0)

# --- multitouch: simultaneous fingers --------------------------------------

func test_simultaneous_fingers_hit_distinct_lanes() -> void:
	var li := _make()
	var seen: Array = []
	li.lane_pressed.connect(func(lane, _t): seen.append(lane))
	# Three fingers down at the same instant in lanes 0, 2, 3.
	li.handle_input_event(_touch(0, true, Vector2(125, 100)), 500.0)
	li.handle_input_event(_touch(1, true, Vector2(625, 100)), 500.0)
	li.handle_input_event(_touch(2, true, Vector2(875, 100)), 500.0)
	assert_eq(seen.size(), 3)
	assert_eq(seen, [0, 2, 3])

func test_release_maps_back_to_the_pressed_lane_per_finger() -> void:
	var li := _make()
	var released: Array = []
	li.lane_released.connect(func(lane, _t): released.append(lane))
	li.handle_input_event(_touch(0, true, Vector2(125, 100)), 0.0)  # finger 0 -> lane 0
	li.handle_input_event(_touch(1, true, Vector2(625, 100)), 0.0)  # finger 1 -> lane 2
	li.handle_input_event(_touch(0, false, Vector2(125, 100)), 10.0)
	assert_eq(released, [0], "only finger 0's lane released")
	li.handle_input_event(_touch(1, false, Vector2(625, 100)), 20.0)
	assert_eq(released, [0, 2])

func test_duplicate_press_for_same_finger_is_ignored() -> void:
	var li := _make()
	var seen: Array = []
	li.lane_pressed.connect(func(lane, _t): seen.append(lane))
	li.handle_input_event(_touch(0, true, Vector2(125, 100)), 0.0)
	li.handle_input_event(_touch(0, true, Vector2(125, 100)), 0.0)
	assert_eq(seen.size(), 1, "a finger already down must not re-fire")

func test_release_without_press_emits_nothing() -> void:
	var li := _make()
	var released: Array = []
	li.lane_released.connect(func(_l, _t): released.append(true))
	li.handle_input_event(_touch(5, false, Vector2(125, 100)), 0.0)
	assert_eq(released.size(), 0)

# --- keyboard / action mapping ---------------------------------------------

func test_keyboard_action_maps_to_lane() -> void:
	var li := _make()
	var pressed: Array = []
	var released: Array = []
	li.lane_pressed.connect(func(lane, t): pressed.append([lane, t]))
	li.lane_released.connect(func(lane, _t): released.append(lane))
	var down := InputEventAction.new()
	down.action = "lane_2"
	down.pressed = true
	li.handle_input_event(down, 777.0)
	assert_eq(pressed.size(), 1)
	assert_eq(pressed[0][0], 2)
	assert_almost_eq(pressed[0][1], 777.0)
	var up := InputEventAction.new()
	up.action = "lane_2"
	up.pressed = false
	li.handle_input_event(up, 800.0)
	assert_eq(released, [2])

func test_keyboard_and_touch_indices_do_not_collide() -> void:
	var li := _make()
	var pressed: Array = []
	li.lane_pressed.connect(func(lane, _t): pressed.append(lane))
	# Touch finger index 0 on lane 0 AND keyboard lane_0 (pseudo-index -1) both
	# register — they are tracked under distinct indices.
	li.handle_input_event(_touch(0, true, Vector2(125, 100)), 0.0)
	var down := InputEventAction.new()
	down.action = "lane_0"
	down.pressed = true
	li.handle_input_event(down, 0.0)
	assert_eq(pressed, [0, 0])

# --- injected time source --------------------------------------------------

func test_injected_time_source_stamps_unhandled_input_path() -> void:
	var li := _make()
	li.time_source = func(): return 4242.0
	var seen: Array = []
	li.lane_pressed.connect(func(_l, t): seen.append(t))
	# Drive through the same path _unhandled_input uses.
	li.handle_input_event(_touch(0, true, Vector2(125, 100)), li._current_time_ms())
	assert_eq(seen.size(), 1)
	assert_almost_eq(seen[0], 4242.0)

# --- drags ignored (taps only in Phase 2) ----------------------------------

func test_screen_drag_is_ignored() -> void:
	var li := _make()
	var seen: Array = []
	li.lane_pressed.connect(func(_l, _t): seen.append(true))
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = Vector2(125, 100)
	li.handle_input_event(drag, 0.0)
	assert_eq(seen.size(), 0)
