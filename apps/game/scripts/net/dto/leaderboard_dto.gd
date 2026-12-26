# LeaderboardDTO — Godot mirror of the Phase-4 leaderboard + player-profile read
# contracts (packages/contracts/src/dto/leaderboards.ts, SPEC §16/§21). snake_case,
# on-wire identical.
#
# Powers the in-game leaderboard screens (the public read-only website is a
# separate app — apps/leaderboards). Rankings are built from ACCEPTED, non-flagged
# submissions only; flagged/removed entries are hidden server-side (SPEC §16), so
# the client simply renders what it is given. Read-only views + a pure query
# builder; redefine nothing.
class_name LeaderboardDTO
extends RefCounted

# LeaderboardScope (mirror leaderboards.ts).
const SCOPE_GLOBAL := "global"
const SCOPE_SONG := "song"
const SCOPE_DIFFICULTY := "difficulty"
const SCOPES := [SCOPE_GLOBAL, SCOPE_SONG, SCOPE_DIFFICULTY]

# Default page size (mirror LeaderboardQuery.limit default).
const DEFAULT_LIMIT := 50
const MAX_LIMIT := 100

# player_progression rank tiers (mirror PlayerProfileStats.rank_tier).
const RANK_TIERS := [
	"rookie", "pulse", "rhythm", "tempo", "resonance", "harmonic", "virtuoso", "legend",
]

# LeaderboardModerationAction (admin; present for parity).
const MOD_FLAG := "flag"
const MOD_UNFLAG := "unflag"
const MOD_REMOVE := "remove"
const MOD_RESTORE := "restore"


# Build the GET /leaderboards query dict from caller options. PURE (no network) so
# it is unit-tested directly. Mirrors the contract's required-filter rules:
#   scope 'song'       → song_id required
#   scope 'difficulty' → song_id + difficulty required
# Omitted/invalid values are dropped so Api.build_query skips them. `chart_version`
# left out ranks the CURRENT published version (comparing like with like, SPEC §16).
static func build_query(opts: Dictionary) -> Dictionary:
	var scope := DtoUtil.s(opts, "scope", SCOPE_GLOBAL)
	if not SCOPES.has(scope):
		scope = SCOPE_GLOBAL
	var q := {"scope": scope}
	var song_id := DtoUtil.s(opts, "song_id")
	if (scope == SCOPE_SONG or scope == SCOPE_DIFFICULTY) and song_id != "":
		q["song_id"] = song_id
	var difficulty := DtoUtil.s(opts, "difficulty")
	if scope == SCOPE_DIFFICULTY and Difficulty.is_valid(difficulty):
		q["difficulty"] = difficulty
	if DtoUtil.has_value(opts, "chart_version"):
		q["chart_version"] = maxi(1, DtoUtil.i(opts, "chart_version", 1))
	var limit := DtoUtil.i(opts, "limit", DEFAULT_LIMIT)
	q["limit"] = clampi(limit, 1, MAX_LIMIT)
	var cursor := DtoUtil.s(opts, "cursor")
	if cursor != "":
		q["cursor"] = cursor
	var around_user := DtoUtil.s(opts, "around_user")
	if around_user != "":
		q["around_user"] = around_user
	return q


# One ranked row (LeaderboardEntry). accuracy is 0..1 (canonical scale). song_*
# / difficulty are present on global/song scopes so a row can name its song.
class Entry:
	var rank: int = 0
	var user_id: String = ""
	var handle: String = ""
	var score: int = 0
	var accuracy: float = 0.0
	var grade: String = "D"
	var max_combo: int = 0
	var full_combo: bool = false
	var perfect_play: bool = false
	var achieved_at: String = ""
	var song_id: String = ""         # "" when null (difficulty scope)
	var song_title: String = ""      # "" when null
	var difficulty: String = ""      # "" when null

	static func from_dict(d: Dictionary) -> Entry:
		var e := Entry.new()
		e.rank = maxi(0, DtoUtil.i(d, "rank"))
		e.user_id = DtoUtil.s(d, "user_id")
		e.handle = DtoUtil.s(d, "handle")
		e.score = maxi(0, DtoUtil.i(d, "score"))
		e.accuracy = clampf(DtoUtil.f(d, "accuracy"), 0.0, 1.0)
		e.grade = DtoUtil.s(d, "grade", "D")
		e.max_combo = maxi(0, DtoUtil.i(d, "max_combo"))
		e.full_combo = DtoUtil.b(d, "full_combo")
		e.perfect_play = DtoUtil.b(d, "perfect_play")
		e.achieved_at = DtoUtil.s(d, "achieved_at")
		e.song_id = DtoUtil.sn(d, "song_id")
		e.song_title = DtoUtil.sn(d, "song_title")
		e.difficulty = DtoUtil.sn(d, "difficulty")
		return e


# GET /leaderboards response (LeaderboardResponse): a page of rows + resolved scope.
class Page:
	var scope: String = LeaderboardDTO.SCOPE_GLOBAL
	var song_id: String = ""         # "" when null
	var difficulty: String = ""      # "" when null
	var has_chart_version: bool = false
	var chart_version: int = 0
	var entries: Array = []          # Array[Entry]
	var next_cursor: String = ""     # "" at the end
	var has_total: bool = false
	var total: int = 0

	static func from_dict(d: Dictionary) -> Page:
		var p := Page.new()
		p.scope = DtoUtil.s(d, "scope", LeaderboardDTO.SCOPE_GLOBAL)
		p.song_id = DtoUtil.sn(d, "song_id")
		p.difficulty = DtoUtil.sn(d, "difficulty")
		p.has_chart_version = DtoUtil.has_value(d, "chart_version")
		p.chart_version = maxi(0, DtoUtil.i(d, "chart_version"))
		p.entries.clear()
		for row in DtoUtil.arr(d, "entries"):
			if row is Dictionary:
				p.entries.append(Entry.from_dict(row))
		p.next_cursor = DtoUtil.sn(d, "next_cursor")
		p.has_total = DtoUtil.has_value(d, "total")
		p.total = maxi(0, DtoUtil.i(d, "total"))
		return p

	func has_more() -> bool:
		return next_cursor != ""


# Aggregate player stats (PlayerProfileStats, SPEC §9/§2C).
class ProfileStats:
	var total_plays: int = 0
	var ranked_submissions: int = 0
	var full_combos: int = 0
	var perfect_plays: int = 0
	var best_grade: String = ""      # "" when null
	var has_avg_accuracy: bool = false
	var avg_accuracy: float = 0.0
	var rank_tier: String = "rookie"
	var level: int = 1
	var xp: int = 0
	var stars: int = 0

	static func from_dict(d: Dictionary) -> ProfileStats:
		var s := ProfileStats.new()
		s.total_plays = maxi(0, DtoUtil.i(d, "total_plays"))
		s.ranked_submissions = maxi(0, DtoUtil.i(d, "ranked_submissions"))
		s.full_combos = maxi(0, DtoUtil.i(d, "full_combos"))
		s.perfect_plays = maxi(0, DtoUtil.i(d, "perfect_plays"))
		s.best_grade = DtoUtil.sn(d, "best_grade")
		s.has_avg_accuracy = DtoUtil.has_value(d, "avg_accuracy")
		s.avg_accuracy = clampf(DtoUtil.f(d, "avg_accuracy"), 0.0, 1.0)
		s.rank_tier = DtoUtil.s(d, "rank_tier", "rookie")
		s.level = maxi(1, DtoUtil.i(d, "level", 1))
		s.xp = maxi(0, DtoUtil.i(d, "xp"))
		s.stars = maxi(0, DtoUtil.i(d, "stars"))
		return s


# A player's best result on one chart (PlayerBestEntry).
class BestEntry:
	var song_id: String = ""
	var song_title: String = ""
	var difficulty: String = Difficulty.EASY
	var chart_version: int = 1
	var score: int = 0
	var accuracy: float = 0.0
	var grade: String = "D"
	var max_combo: int = 0
	var full_combo: bool = false
	var perfect_play: bool = false
	var has_rank: bool = false
	var rank: int = 0
	var achieved_at: String = ""

	static func from_dict(d: Dictionary) -> BestEntry:
		var e := BestEntry.new()
		e.song_id = DtoUtil.s(d, "song_id")
		e.song_title = DtoUtil.s(d, "song_title")
		e.difficulty = DtoUtil.s(d, "difficulty", Difficulty.EASY)
		e.chart_version = maxi(1, DtoUtil.i(d, "chart_version", 1))
		e.score = maxi(0, DtoUtil.i(d, "score"))
		e.accuracy = clampf(DtoUtil.f(d, "accuracy"), 0.0, 1.0)
		e.grade = DtoUtil.s(d, "grade", "D")
		e.max_combo = maxi(0, DtoUtil.i(d, "max_combo"))
		e.full_combo = DtoUtil.b(d, "full_combo")
		e.perfect_play = DtoUtil.b(d, "perfect_play")
		e.has_rank = DtoUtil.has_value(d, "rank")
		e.rank = maxi(0, DtoUtil.i(d, "rank"))
		e.achieved_at = DtoUtil.s(d, "achieved_at")
		return e


# GET /leaderboards/players/:handle response (PlayerProfile).
class PlayerProfile:
	var user_id: String = ""
	var handle: String = ""
	var joined_at: String = ""       # "" when null
	var stats: ProfileStats = null
	var best_entries: Array = []     # Array[BestEntry]

	static func from_dict(d: Dictionary) -> PlayerProfile:
		var p := PlayerProfile.new()
		p.user_id = DtoUtil.s(d, "user_id")
		p.handle = DtoUtil.s(d, "handle")
		p.joined_at = DtoUtil.sn(d, "joined_at")
		p.stats = ProfileStats.from_dict(DtoUtil.obj(d, "stats"))
		p.best_entries.clear()
		for row in DtoUtil.arr(d, "best_entries"):
			if row is Dictionary:
				p.best_entries.append(BestEntry.from_dict(row))
		return p


# POST /leaderboards/moderation response (LeaderboardModerationResult). Present for
# parity (moderation is admin-only / back-office; the game does not call it).
class ModerationResult:
	var submission_id: String = ""
	var action: String = ""
	var flagged: bool = false
	var visible: bool = true
	var created_at: String = ""

	static func from_dict(d: Dictionary) -> ModerationResult:
		var r := ModerationResult.new()
		r.submission_id = DtoUtil.s(d, "submission_id")
		r.action = DtoUtil.s(d, "action")
		r.flagged = DtoUtil.b(d, "flagged")
		r.visible = DtoUtil.b(d, "visible", true)
		r.created_at = DtoUtil.s(d, "created_at")
		return r
