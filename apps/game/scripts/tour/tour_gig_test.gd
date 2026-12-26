# Tests for World Tour Phase C gig integration: the GameFlow gig handoff state
# machine and the pure board gig-context builder. The full scene round-trip
# (board → PLAYING → board) needs the live tree; the offline resolve itself is
# covered by tour_offline_test.
extends TestBase

const TourBoardScript := preload("res://scripts/tour/tour_board.gd")

func after_each() -> void:
	GameFlow.clear_tour_gig()   # never leak gig state into other suites

# --- GameFlow handoff -------------------------------------------------------

func test_no_gig_active_by_default() -> void:
	GameFlow.clear_tour_gig()
	assert_false(GameFlow.is_tour_gig_active())

func test_start_marks_active_and_unplayed() -> void:
	GameFlow.start_tour_gig({"city_id": "synthwave_city", "tile_index": 1, "difficulty": "hard"})
	assert_true(GameFlow.is_tour_gig_active())
	assert_false(bool(GameFlow.pending_tour_gig["played"]))
	assert_eq(String(GameFlow.pending_tour_gig["city_id"]), "synthwave_city")

func test_mark_played_sets_flag_and_submission() -> void:
	GameFlow.start_tour_gig({"city_id": "c", "tile_index": 1})
	GameFlow.mark_tour_gig_played("sub-123")
	assert_true(bool(GameFlow.pending_tour_gig["played"]))
	assert_eq(String(GameFlow.pending_tour_gig["submission_id"]), "sub-123")

func test_mark_played_empty_keeps_prior_submission() -> void:
	GameFlow.start_tour_gig({"city_id": "c", "tile_index": 1})
	GameFlow.mark_tour_gig_played("real-id")
	GameFlow.mark_tour_gig_played("")   # a later offline mark must not clobber it
	assert_eq(String(GameFlow.pending_tour_gig["submission_id"]), "real-id")

func test_mark_played_noop_when_inactive() -> void:
	GameFlow.clear_tour_gig()
	GameFlow.mark_tour_gig_played("x")
	assert_false(GameFlow.is_tour_gig_active())

func test_clear_resets() -> void:
	GameFlow.start_tour_gig({"city_id": "c", "tile_index": 1})
	GameFlow.clear_tour_gig()
	assert_false(GameFlow.is_tour_gig_active())
	assert_true(GameFlow.pending_tour_gig.is_empty())

# --- Pure gig-context builder ----------------------------------------------

func _city() -> TourModels.City:
	return TourModels.City.parse({
		"id": "synthwave_city", "name": "Synthwave City", "tiles": [
			{"type": "start"}, {"type": "venue"}, {"type": "rep", "amount": 5},
			{"type": "headliner", "difficulty": "hard"},
		]})

func _board_at(pos: int) -> TourModels.Board:
	return TourModels.Board.parse({"city_id": "synthwave_city", "position": pos})

func test_context_empty_on_non_gig_tile() -> void:
	# start tile (0) and rep tile (2) are not gigs
	assert_true(TourBoardScript.build_gig_context(_city(), _board_at(0)).is_empty())
	assert_true(TourBoardScript.build_gig_context(_city(), _board_at(2)).is_empty())

func test_context_for_venue() -> void:
	var ctx: Dictionary = TourBoardScript.build_gig_context(_city(), _board_at(1))
	assert_false(ctx.is_empty())
	assert_eq(int(ctx["tile_index"]), 1)
	assert_false(bool(ctx["is_headliner"]))
	assert_eq(String(ctx["difficulty"]), "medium") # default when tile has none

func test_context_for_headliner_carries_difficulty() -> void:
	var ctx: Dictionary = TourBoardScript.build_gig_context(_city(), _board_at(3))
	assert_true(bool(ctx["is_headliner"]))
	assert_eq(String(ctx["difficulty"]), "hard")

func test_context_null_safe() -> void:
	assert_true(TourBoardScript.build_gig_context(null, null).is_empty())
