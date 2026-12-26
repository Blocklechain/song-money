# Smoke test for the 3D board builder (Phase B/D). build_from() must construct
# the board from plain data with no tree + no network, so it is verifiable
# headlessly. Guards the Phase-D visual pass against breaking the data contract
# (right number of tiles, a token, a path) — it does not assert how it looks.
extends TestBase

const TourBoardScript := preload("res://scripts/tour/tour_board.gd")

var _board_node: Node3D = null

func after_each() -> void:
	if _board_node != null and is_instance_valid(_board_node):
		_board_node.free()
		_board_node = null

func _fixture_city() -> TourModels.City:
	return TourModels.City.parse({
		"id": "synthwave_city", "name": "Synthwave City",
		"theme": {"palette": {"bg": "#0b0121", "accent": "#ec4899", "secondary": "#06b6d4"}},
		"milestone_target": 100,
		"tiles": [
			{"type": "start"}, {"type": "venue"}, {"type": "rep", "amount": 5},
			{"type": "venue"}, {"type": "chest", "tier": "common"},
			{"type": "headliner", "difficulty": "hard"},
		]})

func _build() -> Node3D:
	var n: Node3D = TourBoardScript.new()   # NOT in tree → no _ready/network
	n.build_from(_fixture_city(), TourModels.Board.parse({"city_id": "synthwave_city", "position": 3}),
		TourModels.Energy.parse({"encores": 20, "cap": 30}))
	return n

func test_builds_one_mesh_per_tile() -> void:
	_board_node = _build()
	var tiles := 0
	for c in _board_node.get_children():
		if c is MeshInstance3D and String(c.name).begins_with("Tile"):
			tiles += 1
	assert_eq(tiles, 6, "one tile mesh per city tile")

func test_builds_token_and_path() -> void:
	_board_node = _build()
	assert_not_null(_board_node.get_node_or_null("Avatar"), "player token exists")
	assert_not_null(_board_node.get_node_or_null("BoardPath"), "board path ring exists")

func test_token_sits_on_the_current_tile() -> void:
	_board_node = _build()
	var avatar: Node3D = _board_node.get_node_or_null("Avatar")
	var tile3: Node3D = _board_node.get_node_or_null("Tile3_venue")
	assert_not_null(avatar); assert_not_null(tile3)
	# Avatar x/z should match tile 3's (y is lifted); compare on the plane.
	assert_almost_eq(avatar.position.x, tile3.position.x, 0.001, "token on current tile x")
	assert_almost_eq(avatar.position.z, tile3.position.z, 0.001, "token on current tile z")

func test_rebuild_replaces_tiles_not_accumulates() -> void:
	_board_node = _build()
	_board_node.build_from(_fixture_city(),
		TourModels.Board.parse({"city_id": "synthwave_city", "position": 0}),
		TourModels.Energy.parse({"encores": 5, "cap": 30}))
	var live := 0
	for c in _board_node.get_children():
		if c is MeshInstance3D and String(c.name).begins_with("Tile"):
			live += 1
	assert_eq(live, 6, "rebuild yields 6 tiles, not 12 (old ones freed)")
