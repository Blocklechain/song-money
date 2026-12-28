# Emblade challenge catalog + board placement: the catalog is non-empty with well
# shaped rows, picks are deterministic in the seed, and every board carries a fixed
# number of Emblade's Challenge squares (never from the random pool).
extends TestBase

func test_catalog_shape() -> void:
	assert_true(EmbladeSongs.count() >= 1, "catalog non-empty")
	for row in EmbladeSongs.all():
		assert_true(String(row["id"]) != "", "row has an id")
		assert_true(String(row["title"]) != "", "row has a title")

func test_pick_is_deterministic() -> void:
	var a := EmbladeSongs.pick(12345)
	var b := EmbladeSongs.pick(12345)
	assert_eq(String(a.id), String(b.id), "same seed → same track")
	assert_true(EmbladeSongs.title_for(String(a.id)) != "", "title resolves")

func test_board_has_challenge_squares() -> void:
	var b := BoardModel.melody_meadow()
	var challenges := 0
	for t in b.tiles:
		if (t as BoardModel.TileDef).type == BoardModel.T_CHALLENGE:
			challenges += 1
	assert_eq(challenges, 2, "exactly 2 Emblade's Challenge squares")
	# Placement must not disturb the fixed event/landmark counts or the ring size.
	assert_eq(b.tile_count, 28)
	assert_eq(b.tiles.size(), 28)
	var events := 0
	for t in b.tiles:
		if (t as BoardModel.TileDef).type == BoardModel.T_EVENT:
			events += 1
	assert_eq(events, 3, "still exactly 3 event tiles")

func test_challenges_are_deterministic() -> void:
	var a := BoardModel.melody_meadow()
	var b := BoardModel.melody_meadow()
	for i in range(a.tiles.size()):
		assert_eq((a.tiles[i] as BoardModel.TileDef).type,
			(b.tiles[i] as BoardModel.TileDef).type, "tile %d stable" % i)
