# Tests the catalog-song source seam (World Tour follow-up): GameScene prefers a
# player-downloaded song's cached assets and falls back to the fixture when the
# song isn't cached. The download/cache pipeline (R2) is gated; this verifies the
# path convention + the graceful fallback so real songs are a drop-in once cached.
extends TestBase

const GameScript := preload("res://scenes/game/game.gd")

func test_cache_path_convention() -> void:
	var p := GameScript.song_cache_paths("abc-123", "hard")
	assert_eq(String(p["chart"]), "user://songs/abc-123/hard.json")
	assert_eq(String(p["audio"]), "user://songs/abc-123/audio.ogg")

func test_load_song_false_when_uncached() -> void:
	var g = GameScript.new()
	assert_false(g._load_song("definitely-not-cached", "medium"), "uncached song → fixture fallback")
	assert_false(g._load_song("", "medium"), "empty id → no song load")
	g.free()
