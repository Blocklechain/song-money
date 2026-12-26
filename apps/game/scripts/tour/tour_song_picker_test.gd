# Tests for TourSongPicker — deterministic selection + difficulty scaling.
extends TestBase

func _songs() -> Array:
	return [
		{"song_id": "a", "title": "Alpha", "difficulties": ["easy", "medium", "hard"]},
		{"song_id": "b", "title": "Bravo", "difficulties": ["easy", "medium"]},
		{"song_id": "c", "title": "Charlie", "difficulties": ["hard"]},
	]

func test_pick_is_deterministic_by_seed() -> void:
	var p1 := TourSongPicker.pick(_songs(), {"difficulty": "medium"}, 42)
	var p2 := TourSongPicker.pick(_songs(), {"difficulty": "medium"}, 42)
	assert_eq(String(p1["song_id"]), String(p2["song_id"]))

func test_different_seeds_can_pick_different_songs() -> void:
	var seen := {}
	for s in range(40):
		seen[String(TourSongPicker.pick(_songs(), {"difficulty": "easy"}, s)["song_id"])] = true
	assert_true(seen.size() >= 2, "varied seeds spread across the catalog")

func test_empty_catalog_returns_empty() -> void:
	assert_true(TourSongPicker.pick([], {"difficulty": "medium"}, 1).is_empty())
	# songs with no published difficulties are not playable
	assert_true(TourSongPicker.pick([{"song_id": "x", "title": "X", "difficulties": []}], {}, 1).is_empty())

func test_scaled_difficulty_base_is_tile() -> void:
	assert_eq(TourSongPicker.scaled_difficulty(["easy", "medium", "hard"], {"difficulty": "easy"}), "easy")
	assert_eq(TourSongPicker.scaled_difficulty(["easy", "medium", "hard"], {"difficulty": "medium"}), "medium")

func test_headliner_bumps_up() -> void:
	assert_eq(TourSongPicker.scaled_difficulty(["easy", "medium", "hard"],
		{"difficulty": "medium", "is_headliner": true}), "hard")

func test_city_tier_raises_floor() -> void:
	assert_eq(TourSongPicker.scaled_difficulty(["easy", "medium", "hard"],
		{"difficulty": "easy", "city_tier": 2}), "medium")

func test_bumps_clamp_to_hard() -> void:
	assert_eq(TourSongPicker.scaled_difficulty(["easy", "medium", "hard"],
		{"difficulty": "hard", "is_headliner": true, "city_tier": 5}), "hard")

func test_clamps_to_what_song_offers() -> void:
	# target is hard but the song only has easy/medium → nearest available (medium)
	assert_eq(TourSongPicker.scaled_difficulty(["easy", "medium"],
		{"difficulty": "hard"}), "medium")
	# song only offers hard → that's what you get even for an easy tile
	assert_eq(TourSongPicker.scaled_difficulty(["hard"], {"difficulty": "easy"}), "hard")

func test_picked_difficulty_respects_song() -> void:
	# force selection of song "c" (hard-only) by scanning seeds
	var diff := ""
	for s in range(80):
		var p := TourSongPicker.pick(_songs(), {"difficulty": "easy"}, s)
		if String(p["song_id"]) == "c":
			diff = String(p["difficulty"]); break
	assert_eq(diff, "hard", "hard-only song always resolves to hard")
