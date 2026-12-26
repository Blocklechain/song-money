# leaderboard_service_test.gd — the LeaderboardService facade + its pure query
# builder (SPEC §16/§21/§23). Reads are public and work offline (bundled
# fixtures, labelled FIXTURE). Offline calls resolve synchronously.
extends TestBase

var _svc: LeaderboardService

func before_each() -> void:
	_svc = LeaderboardService.new()
	Api.set_offline(true)
	Api._clear_session()

func after_each() -> void:
	Api.set_offline(false)

# --- pure query builder (no network) ---------------------------------------
func test_build_query_defaults_global() -> void:
	var q := LeaderboardService.build_query({})
	assert_eq(q["scope"], "global")
	assert_eq(q["limit"], 50, "default page size")
	assert_false(q.has("song_id"), "global scope carries no song filter")

func test_build_query_song_scope_requires_song_id() -> void:
	# song scope with a song_id keeps it; without one, it is dropped (the server
	# rejects the incomplete query — the client never guesses a filter).
	var q := LeaderboardService.build_query({"scope": "song", "song_id": "11111111-1111-4111-8111-111111111111"})
	assert_eq(q["song_id"], "11111111-1111-4111-8111-111111111111")
	var q2 := LeaderboardService.build_query({"scope": "song"})
	assert_false(q2.has("song_id"), "no song_id supplied → omitted")

func test_build_query_difficulty_scope() -> void:
	var q := LeaderboardService.build_query({
		"scope": "difficulty", "song_id": "11111111-1111-4111-8111-111111111111",
		"difficulty": "hard", "chart_version": 3, "limit": 500,
	})
	assert_eq(q["difficulty"], "hard")
	assert_eq(q["chart_version"], 3)
	assert_eq(q["limit"], 100, "limit clamped to the contract max (100)")

func test_build_query_rejects_bad_scope_and_difficulty() -> void:
	var q := LeaderboardService.build_query({"scope": "galaxy", "difficulty": "impossible"})
	assert_eq(q["scope"], "global", "unknown scope → global")
	assert_false(q.has("difficulty"), "invalid difficulty dropped")

# --- offline reads (fixture-served) ----------------------------------------
func test_fetch_global_board_offline() -> void:
	var page = await _svc.fetch({"scope": "global"})
	assert_not_null(page, "offline board served from fixture")
	assert_eq(page.scope, "global")
	assert_eq(page.entries.size(), 3)
	assert_eq(page.entries[0].handle, "violet_wave")
	assert_eq(_svc.last_source(), ApiResult.Source.FIXTURE, "honestly labelled fixture source")

func test_fetch_player_profile_offline() -> void:
	var p = await _svc.fetch_player("dev_player")
	assert_not_null(p)
	assert_eq(p.handle, "dev_player")
	assert_eq(p.stats.level, 14)

func test_fetch_shareable_offline() -> void:
	var share = await _svc.fetch_shareable("bbbbbbbb-0001-4bbb-8bbb-bbbbbbbbbbbb")
	assert_not_null(share)
	assert_eq(share.grade, "S")
	assert_eq(share.rank, 1)

func test_fetch_next_none_when_no_cursor() -> void:
	var page = await _svc.fetch({"scope": "global"})
	assert_false(page.has_more(), "fixture page is complete")
	var nxt = await _svc.fetch_next(page, {})
	assert_null(nxt, "no next page when the cursor is null")
