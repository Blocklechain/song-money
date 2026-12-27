# The World Board renders its tile ring, landmarks and token from a BoardState
# without a tree or network — the headless smoke test that catches a broken scene
# build before it reaches a device.
extends TestBase

const WorldBoardScript := preload("res://scenes/board/world_board.gd")

func _board_node() -> Node:
	# NOT added to the tree → _ready()/BoardStore/GameFlow are never touched.
	return WorldBoardScript.new()

func test_builds_one_tile_per_board_tile() -> void:
	var b = _board_node()
	var state := BoardState.new_player(BoardModel.melody_meadow())
	b.build_board(state)
	assert_eq(b._tile_nodes.size(), state.board.tile_count, "a node per tile")
	b.free()

func test_builds_a_node_per_landmark() -> void:
	var b = _board_node()
	var state := BoardState.new_player(BoardModel.melody_meadow())
	b.build_board(state)
	assert_eq(b._landmark_nodes.size(), state.board.landmarks.size(), "a node per landmark")
	for lm in state.board.landmarks:
		assert_true(b._landmark_nodes.has((lm as BoardModel.LandmarkDef).id), "landmark present")
	b.free()

func test_builds_the_player_token_at_start() -> void:
	var b = _board_node()
	var state := BoardState.new_player(BoardModel.melody_meadow())
	b.build_board(state)
	assert_true(b._token != null, "token built")
	# Token sits above the start tile (index 0) on a fresh board.
	var tile0: Node3D = b._tile_nodes[0]
	assert_true(b._token.position.distance_to(tile0.position) < 2.0, "token starts at tile 0")
	b.free()

func test_rebuild_tracks_new_position() -> void:
	var b = _board_node()
	var state := BoardState.new_player(BoardModel.melody_meadow())
	state.position = 4
	b.build_board(state)
	var tile4: Node3D = b._tile_nodes[4]
	assert_true(b._token.position.distance_to(tile4.position) < 2.0, "token placed at saved position")
	b.free()
