# song_downloader_test.gd — pure (no-socket) coverage of SongDownloader's cache
# contract + ApiConfig's asset-origin resolution. The real HTTP download is
# validated end-to-end against the dev asset origin (services/assets-origin), not
# here — these lock the offline-safe logic: cache detection, path convention,
# graceful refusal, and base-URL precedence.
extends TestBase

const TEST_ID := "_dltest_song"

func _base() -> String:
	return "user://songs/%s" % TEST_ID

func _clean() -> void:
	var base := _base()
	var dir := DirAccess.open(base)
	if dir != null:
		dir.list_dir_begin()
		var name := dir.get_next()
		while name != "":
			if not dir.current_is_dir():
				dir.remove(name)
			name = dir.get_next()
		dir.list_dir_end()
		DirAccess.remove_absolute(base)

func before_each() -> void:
	_clean()

func after_each() -> void:
	_clean()

func _touch(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(_base())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

# --- cache detection --------------------------------------------------------
func test_base_dir_convention() -> void:
	var dl := SongDownloader.new()
	assert_eq(dl.base_dir_for("abc"), "user://songs/abc", "cache dir follows GameScene convention")

func test_is_cached_false_when_absent() -> void:
	var dl := SongDownloader.new()
	assert_false(dl.is_cached(TEST_ID, ["easy"]), "uncached song is not cached")

func test_is_cached_needs_audio_and_every_difficulty() -> void:
	var dl := SongDownloader.new()
	# only a chart, no audio → not cached
	_touch("%s/easy.json" % _base(), "{}")
	assert_false(dl.is_cached(TEST_ID, ["easy"]), "chart without audio is not cached")
	# add audio → the single difficulty is now cached
	_touch("%s/audio.ogg" % _base(), "OggS")
	assert_true(dl.is_cached(TEST_ID, ["easy"]), "chart + audio is cached")
	# a second requested difficulty that is missing → not cached
	assert_false(dl.is_cached(TEST_ID, ["easy", "hard"]), "missing difficulty breaks cached")

# --- graceful refusal (never throws, never half-creates) --------------------
func test_ensure_refuses_without_config() -> void:
	var dl := SongDownloader.new()
	var r1: Dictionary = await dl.ensure("", ["easy"])
	assert_false(r1.get("ok"), "empty song_id refused")
	var r2: Dictionary = await dl.ensure("x", ["easy"])  # asset_base unset
	assert_false(r2.get("ok"), "missing asset_base refused")
	assert_false(dl.is_cached("x", ["easy"]), "refusal creates nothing")

# --- URL resolution ---------------------------------------------------------
func test_resolve_direct_builds_origin_urls() -> void:
	var dl := SongDownloader.new()
	dl.asset_base = "http://origin.example"
	var r: Dictionary = await dl._resolve_urls("sid", ["easy", "hard"])
	assert_true(r.get("ok"), "direct resolve ok")
	assert_eq(r["charts"]["easy"], "http://origin.example/songs/sid/easy.json")
	assert_eq(r["charts"]["hard"], "http://origin.example/songs/sid/hard.json")
	assert_eq(r["audio"], "http://origin.example/songs/sid/audio.ogg")

# --- ApiConfig asset-origin precedence --------------------------------------
func test_effective_asset_base_falls_back_to_api() -> void:
	var cfg := ApiConfig.new()
	cfg.base_url = "http://api.example"
	cfg.asset_base_url = ""
	assert_eq(cfg.effective_asset_base(), "http://api.example", "falls back to API base when unset")

func test_effective_asset_base_prefers_dedicated_origin() -> void:
	var cfg := ApiConfig.new()
	cfg.base_url = "http://api.example"
	cfg.asset_base_url = "http://assets.example"
	assert_eq(cfg.effective_asset_base(), "http://assets.example", "dedicated asset origin wins")
