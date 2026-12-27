# The board always has exactly 3 event tiles, each a distinct mini-game kind.
extends TestBase

func test_melody_meadow_has_three_distinct_events() -> void:
	var b := BoardModel.melody_meadow()
	var kinds: Array = []
	for t in b.tiles:
		if t.type == BoardModel.T_EVENT:
			kinds.append(int(t.event_kind))
	assert_eq(kinds.size(), 3, "exactly 3 event tiles")
	kinds.sort()
	assert_eq(kinds, [1, 2, 3], "three distinct event kinds (1/2/3)")

func test_events_are_not_random() -> void:
	# The generator strips T_EVENT from the weighted pool, so the count is exactly
	# the explicit placement regardless of seed.
	var count := 0
	for t in BoardModel.melody_meadow().tiles:
		if t.type == BoardModel.T_EVENT:
			count += 1
	assert_eq(count, 3)

func test_event_kind_is_zero_for_non_events() -> void:
	for t in BoardModel.melody_meadow().tiles:
		if t.type != BoardModel.T_EVENT:
			assert_eq(int(t.event_kind), 0, "non-event tiles carry no event kind")
