# Tests for TourModels — defensive parsing of the /tour payloads.
extends TestBase

func test_energy_parse_and_full() -> void:
	var e := TourModels.Energy.parse({"encores": 12, "cap": 30, "regen_seconds": 360})
	assert_eq(e.encores, 12)
	assert_eq(e.cap, 30)
	assert_false(e.is_full())
	assert_true(TourModels.Energy.parse({"encores": 30, "cap": 30}).is_full())

func test_energy_parse_defaults_on_missing() -> void:
	var e := TourModels.Energy.parse({})
	assert_eq(e.cap, 30)
	assert_true(e.regen_seconds >= 1)

func test_city_parse_tiles() -> void:
	var c := TourModels.City.parse({
		"id": "synthwave_city", "name": "Synthwave City", "tier": 1, "milestone_target": 100,
		"tiles": [{"type": "start"}, {"type": "venue"}, {"type": "headliner"}],
	})
	assert_eq(c.id, "synthwave_city")
	assert_eq(c.tile_count(), 3)
	assert_eq(c.tile_at(2).type, "headliner")
	assert_eq(c.tile_at(99).type, "unknown") # out of range is safe

func test_sync_parse_with_and_without_board() -> void:
	var s := TourModels.Sync.parse({
		"energy": {"encores": 5, "cap": 30},
		"board": {"city_id": "synthwave_city", "position": 2, "rep": 40, "headliner_cleared": true},
		"chests": [{"id": "c1", "tier": "rare", "city_id": "synthwave_city"}],
	})
	assert_not_null(s.board)
	assert_eq(s.board.position, 2)
	assert_eq(s.board.rep, 40)
	assert_true(s.board.headliner_cleared)
	assert_eq(s.chests.size(), 1)
	assert_eq(s.chests[0].tier, "rare")

	var none := TourModels.Sync.parse({"energy": {"encores": 1}})
	assert_null(none.board)
	assert_eq(none.chests.size(), 0)
