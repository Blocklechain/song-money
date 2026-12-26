# SessionDTO — Godot mirror of the Phase-4 ranked-session contracts
# (packages/contracts/src/dto/sessions.ts, SPEC §16). Field names are snake_case
# and byte-identical to the contract so server JSON deserialises without
# remapping (like the Phase-2 Chart and Phase-3 CatalogDTO mirrors).
#
# A ranked session is opened BEFORE a song is played and binds one attempt to a
# specific (user, song, difficulty, chart_version). The server pins the current
# published chart to the session and returns its identity (chart_id, content hash,
# note_count, max_score). The client can then ASSERT it is playing the exact chart
# it will be scored against (SPEC §16 chart-version binding) before trusting the
# board. Nothing here is redefined — these are read-only views + request builders.
class_name SessionDTO
extends RefCounted

# SessionStatus (mirror sessions.ts SessionStatus).
const STATUS_OPEN := "open"
const STATUS_SUBMITTED := "submitted"
const STATUS_INVALID := "invalid"


# POST /sessions request body (RankedSessionStart). The client names the song,
# difficulty and the published chart_version it intends to play; the server
# rejects (409) when that version is not the current published one.
class StartRequest:
	var song_id: String = ""
	var difficulty: String = Difficulty.EASY
	var chart_version: int = 1

	static func make(song_id: String, difficulty: String, chart_version: int) -> StartRequest:
		var r := StartRequest.new()
		r.song_id = song_id
		r.difficulty = difficulty
		r.chart_version = maxi(1, chart_version)
		return r

	func to_dict() -> Dictionary:
		return {
			"song_id": song_id,
			"difficulty": difficulty,
			"chart_version": chart_version,
		}


# The opened ranked session (RankedSession). Carries the resolved chart identity
# the session is pinned to — all from the server, never the client.
class RankedSession:
	var session_id: String = ""
	var user_id: String = ""
	var song_id: String = ""
	var chart_id: String = ""
	var difficulty: String = Difficulty.EASY
	var chart_version: int = 1
	var chart_content_hash: String = ""
	var note_count: int = 0
	var max_score: int = 0
	var ranked: bool = true
	var status: String = SessionDTO.STATUS_OPEN
	var started_at: String = ""
	var server_time: String = ""

	static func from_dict(d: Dictionary) -> RankedSession:
		var s := RankedSession.new()
		s.session_id = DtoUtil.s(d, "session_id")
		s.user_id = DtoUtil.s(d, "user_id")
		s.song_id = DtoUtil.s(d, "song_id")
		s.chart_id = DtoUtil.s(d, "chart_id")
		s.difficulty = DtoUtil.s(d, "difficulty", Difficulty.EASY)
		s.chart_version = maxi(1, DtoUtil.i(d, "chart_version", 1))
		s.chart_content_hash = DtoUtil.s(d, "chart_content_hash")
		s.note_count = maxi(0, DtoUtil.i(d, "note_count"))
		s.max_score = maxi(0, DtoUtil.i(d, "max_score"))
		s.ranked = DtoUtil.b(d, "ranked", true)
		s.status = DtoUtil.s(d, "status", SessionDTO.STATUS_OPEN)
		s.started_at = DtoUtil.s(d, "started_at")
		s.server_time = DtoUtil.s(d, "server_time")
		return s

	func is_open() -> bool:
		return status == SessionDTO.STATUS_OPEN

	# Competitive-integrity guard (SPEC §16): the client should refuse to submit a
	# ranked score unless the chart it actually played matches the one the server
	# pinned to this session (content hash + note count). A cached/stale chart that
	# diverges means the player would be scored against bytes they did not play.
	func matches_chart(chart: Chart) -> bool:
		if chart == null:
			return false
		if chart_content_hash != "" and chart.content_hash != chart_content_hash:
			return false
		return chart.note_count == note_count
