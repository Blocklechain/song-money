# LeaderboardService — typed, UI-facing facade over the Phase-4 leaderboard +
# player-profile reads (SPEC §16/§21). Parses the ApiClient envelopes into
# LeaderboardDTO / ScoreDTO mirrors for the in-game board + profile screens.
#
# NOT an autoload (project.godot is owned by the lead) — a leaderboard screen
# instances it: `var boards := LeaderboardService.new()`. The reads are PUBLIC
# and work offline (the ApiClient serves bundled fixtures, labelled
# Source.FIXTURE), so the screens render in headless/offline dev. Flagged/removed
# entries are hidden server-side (SPEC §16); the client renders what it is given.
class_name LeaderboardService
extends RefCounted

var _last_error: String = ""
var _last_code: String = ""
var _last_source: int = ApiResult.Source.NETWORK

func last_error() -> String:
	return _last_error

func last_code() -> String:
	return _last_code

# Source of the last result (NETWORK / FIXTURE / CLIENT) so a screen can honestly
# label an offline/fixture-served board.
func last_source() -> int:
	return _last_source

func _note(res: ApiResult) -> void:
	if res == null:
		_last_error = "no response"
		_last_code = "internal"
		_last_source = ApiResult.Source.CLIENT
		return
	_last_source = res.source
	if res.ok:
		_last_error = ""
		_last_code = ""
	else:
		_last_error = res.message
		_last_code = res.code

# Pure query builder (delegates to the DTO). Exposed so a screen can build + cache
# a query, and so it is unit-tested without a network.
static func build_query(opts: Dictionary) -> Dictionary:
	return LeaderboardDTO.build_query(opts)

# Fetch a ranked page. `opts`: scope (global|song|difficulty), song_id,
# difficulty, chart_version, limit, cursor, around_user (see LeaderboardDTO).
func fetch(opts: Dictionary = {}) -> LeaderboardDTO.Page:
	var query := LeaderboardDTO.build_query(opts)
	var res: ApiResult = await Api.get_leaderboard(query)
	_note(res)
	if res == null or not res.ok:
		return null
	return LeaderboardDTO.Page.from_dict(res.data)

# Fetch the next page for an already-fetched page (carries scope + filters + the
# opaque cursor). Returns null when there is no further page.
func fetch_next(page: LeaderboardDTO.Page, opts: Dictionary = {}) -> LeaderboardDTO.Page:
	if page == null or not page.has_more():
		return null
	var next_opts := opts.duplicate(true)
	next_opts["scope"] = page.scope
	if page.song_id != "":
		next_opts["song_id"] = page.song_id
	if page.difficulty != "":
		next_opts["difficulty"] = page.difficulty
	next_opts["cursor"] = page.next_cursor
	return await fetch(next_opts)

# Fetch a public player profile by handle (username).
func fetch_player(handle: String) -> LeaderboardDTO.PlayerProfile:
	var res: ApiResult = await Api.get_player_profile(handle)
	_note(res)
	if res == null or not res.ok:
		return null
	return LeaderboardDTO.PlayerProfile.from_dict(res.data)

# Fetch a shareable result card (accepted submissions only; flagged/removed 404).
func fetch_shareable(submission_id: String) -> ScoreDTO.ShareableResult:
	var res: ApiResult = await Api.get_shareable_result(submission_id)
	_note(res)
	if res == null or not res.ok:
		return null
	return ScoreDTO.ShareableResult.from_dict(res.data)
