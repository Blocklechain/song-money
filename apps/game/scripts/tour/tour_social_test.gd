# Smoke test for the TourSocial (PvP + liveops) screen. build_ui()/populate()
# build from plain data with no tree/network, so they're verifiable headlessly.
extends TestBase

const TourSocialScript := preload("res://scripts/tour/tour_social.gd")

var _node: Control = null

func after_each() -> void:
	if _node != null and is_instance_valid(_node):
		_node.free()
		_node = null
	GameFlow.clear_tour_gig()

func _built() -> Control:
	var n: Control = TourSocialScript.new()
	n.build_ui()
	return n

func test_build_ui_is_safe_without_tree() -> void:
	_node = _built()
	assert_true(_node.get_child_count() > 0, "screen builds its scaffold")

func test_populate_lists_challenges_and_coop() -> void:
	_node = _built()
	var challenges := [
		TourModels.Challenge.parse({"id": "c1", "owner_id": "rivalrival", "song_id": "s", "score": 820000, "grade": "A"}),
		TourModels.Challenge.parse({"id": "c2", "owner_id": "me", "song_id": "s", "score": 910000, "grade": "S"}),
	]
	var events := [TourModels.CoopEvent.parse({"id": "e1", "name": "Neon Nights", "target": 100, "progress": 40})]
	_node.populate(challenges, events, "e1")
	# find the challenge list box + assert it has 2 rows (HBox each)
	assert_true(_count_descendants(_node, "HBoxContainer") >= 2, "a row per challenge")
	assert_true(_count_descendants(_node, "ProgressBar") >= 1, "a meter per coop event")

func test_populate_empty_shows_placeholders() -> void:
	_node = _built()
	_node.populate([], [])
	# no crash, no rows; placeholders are Labels (always present)
	assert_true(_count_descendants(_node, "ProgressBar") == 0, "no meters when no events")

func _count_descendants(n: Node, cls: String) -> int:
	var count := 0
	for c in n.get_children():
		if c.get_class() == cls:
			count += 1
		count += _count_descendants(c, cls)
	return count
