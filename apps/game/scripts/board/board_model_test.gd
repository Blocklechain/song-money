# Board definitions must be data-driven, deterministic and versioned so a
# player's board never changes unexpectedly between sessions (World Board §9/§19).
extends TestBase

func test_flagship_shape() -> void:
	var b := BoardModel.melody_meadow()
	assert_eq(b.board_id, 1)
	assert_eq(b.name, "Melody Meadow")
	assert_eq(b.tile_count, 28)
	assert_eq(b.tiles.size(), 28)
	assert_eq(b.landmarks.size(), 5)
	assert_eq(b.next_board_id, 2)

func test_start_tile_is_index_zero() -> void:
	var b := BoardModel.melody_meadow()
	assert_eq((b.tiles[0] as BoardModel.TileDef).type, BoardModel.T_START)

func test_generation_is_deterministic() -> void:
	var a := BoardModel.melody_meadow()
	var b := BoardModel.melody_meadow()
	for i in range(a.tiles.size()):
		assert_eq((a.tiles[i] as BoardModel.TileDef).type,
			(b.tiles[i] as BoardModel.TileDef).type, "tile %d stable across generation" % i)

func test_every_landmark_has_a_tile() -> void:
	var b := BoardModel.melody_meadow()
	var lm_tiles := 0
	for t in b.tiles:
		var td := t as BoardModel.TileDef
		if td.type == BoardModel.T_LANDMARK:
			lm_tiles += 1
			assert_true(b.landmark_by_id(td.landmark_id) != null,
				"landmark tile binds a real landmark: %s" % td.landmark_id)
	assert_eq(lm_tiles, 5, "one landmark tile per landmark")

func test_tile_indices_are_contiguous() -> void:
	var b := BoardModel.melody_meadow()
	for i in range(b.tiles.size()):
		assert_eq((b.tiles[i] as BoardModel.TileDef).index, i)

func test_landmark_upgrade_cost_increases() -> void:
	var b := BoardModel.melody_meadow()
	var lm := b.landmark_by_id("starter_stage") as BoardModel.LandmarkDef
	assert_eq(lm.upgrade_cost(0), 80)
	for lvl in range(1, lm.max_level):
		assert_true(lm.upgrade_cost(lvl) > lm.upgrade_cost(lvl - 1),
			"stage %d costs more than %d" % [lvl, lvl - 1])
