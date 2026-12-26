# ProgressionDTO — Godot mirror of the Phase-5 player-progression contracts
# (packages/contracts/src/progression.ts + dto/progression.ts, SPEC §9/§16).
# snake_case, on-wire identical.
#
# Progression is SERVER-AUTHORITATIVE and awarded ONLY on an ACCEPTED ranked
# submission (SPEC §9/§16). This client mirror is READ-ONLY: it parses the
# progression / achievements / challenges the server returns and the award
# result echoed back from a score submission, and it exposes the PURE level /
# rank / star math so the UI can compute progress bars + badges offline. There
# is deliberately NO client "set progression" path — nothing here can grant XP,
# stars or ranks (no pay-to-win, no gambling — SPEC §9/§10).
#
# The level curve, rank thresholds and star rules are ported BYTE-FOR-BYTE from
# the contract constants so the client and the server award engine compute
# identical results (SPEC §17 "Godot consumes a mirrored contract").
class_name ProgressionDTO
extends RefCounted

# ---- Rank tiers (SPEC §9 ladder; lowest → highest) ------------------------
const RANK_ROOKIE := "rookie"
const RANK_PULSE := "pulse"
const RANK_RHYTHM := "rhythm"
const RANK_TEMPO := "tempo"
const RANK_RESONANCE := "resonance"
const RANK_HARMONIC := "harmonic"
const RANK_VIRTUOSO := "virtuoso"
const RANK_LEGEND := "legend"
const RANK_TIERS := [
	RANK_ROOKIE, RANK_PULSE, RANK_RHYTHM, RANK_TEMPO,
	RANK_RESONANCE, RANK_HARMONIC, RANK_VIRTUOSO, RANK_LEGEND,
]
# Level thresholds (inclusive lower bound) each tier begins at (mirror
# RANK_TIER_MIN_LEVEL).
const RANK_TIER_MIN_LEVEL := {
	RANK_ROOKIE: 1, RANK_PULSE: 10, RANK_RHYTHM: 20, RANK_TEMPO: 35,
	RANK_RESONANCE: 50, RANK_HARMONIC: 65, RANK_VIRTUOSO: 80, RANK_LEGEND: 95,
}

# ---- Level curve parameters (mirror progression.ts) -----------------------
const LEVEL_XP_BASE := 500.0
const LEVEL_XP_EXPONENT := 1.5
const MAX_LEVEL := 100

# ---- Stars ----------------------------------------------------------------
const MAX_STARS_PER_CHART := 3

# ---- Achievement enums (mirror AchievementCategory / AchievementUnlockKind) -
const ACH_CATEGORIES := ["milestone", "skill", "discovery", "progression", "artist"]
const ACH_UNLOCK_KINDS := [
	"first_play", "full_combo", "perfect_play", "s_grade",
	"full_combo_count", "perfect_play_count", "s_grade_count",
	"songs_played_count", "distinct_songs_count", "distinct_artists_count",
	"star_count", "level_reached", "max_combo_reached",
]

# ---- Challenge enums (mirror ChallengePeriod / ChallengeKind / ChallengeStatus)
const PERIOD_DAILY := "daily"
const PERIOD_WEEKLY := "weekly"
const CHALLENGE_KINDS := [
	"play_songs", "earn_stars", "full_combos", "perfect_plays",
	"accurate_plays", "distinct_artists", "score_total",
]
const STATUS_ACTIVE := "active"
const STATUS_COMPLETED := "completed"
const STATUS_EXPIRED := "expired"

# ===========================================================================
# PURE level / rank / star math (byte-identical to the contract — SPEC §9/§17).
# Covered headless by progression_dto_test.gd.
# ===========================================================================

# Cumulative XP required to REACH `level` (level 1 ⇒ 0).
static func xp_to_reach_level(level: int) -> int:
	var l := clampi(level, 1, MAX_LEVEL)
	if l <= 1:
		return 0
	return int(round(LEVEL_XP_BASE * pow(float(l - 1), LEVEL_XP_EXPONENT)))

# The level a given total XP corresponds to (1..MAX_LEVEL). Exact inverse of
# xp_to_reach_level by a monotonic scan — no boundary drift (SPEC §9).
static func level_for_xp(xp: int) -> int:
	var total := maxi(0, xp)
	if total <= 0:
		return 1
	var level := 1
	while level < MAX_LEVEL and total >= xp_to_reach_level(level + 1):
		level += 1
	return level

# The rank tier for a given level (SPEC §9).
static func rank_tier_for_level(level: int) -> String:
	var l := maxi(1, level)
	var tier := RANK_ROOKIE
	for t in RANK_TIERS:
		if l >= int(RANK_TIER_MIN_LEVEL[t]):
			tier = t
	return tier

static func rank_tier_for_xp(xp: int) -> String:
	return rank_tier_for_level(level_for_xp(xp))

# The best star rating a result earns on its chart (0..3; floor 1 on a clear).
static func star_rating_for(grade: String, full_combo: bool, perfect_play: bool) -> int:
	if perfect_play or grade == "S":
		return 3
	if full_combo or grade == "A" or grade == "B":
		return 2
	return 1

# XP INTO the current level and XP span OF the current level (for a progress bar).
static func xp_into_level(xp: int) -> int:
	return maxi(0, xp - xp_to_reach_level(level_for_xp(xp)))

static func xp_for_level(xp: int) -> int:
	var lvl := level_for_xp(xp)
	if lvl >= MAX_LEVEL:
		return 0
	return maxi(0, xp_to_reach_level(lvl + 1) - xp_to_reach_level(lvl))

# ===========================================================================
# Data mirrors (read-only; snake_case; inner class + static from_dict).
# ===========================================================================

class ProgressionTotals:
	var songs_played: int = 0
	var distinct_songs: int = 0
	var distinct_artists: int = 0
	var ranked_submissions: int = 0
	var full_combos: int = 0
	var perfect_plays: int = 0
	var s_grades: int = 0
	var best_combo: int = 0

	static func from_dict(d: Dictionary) -> ProgressionTotals:
		var t := ProgressionTotals.new()
		t.songs_played = maxi(0, DtoUtil.i(d, "songs_played"))
		t.distinct_songs = maxi(0, DtoUtil.i(d, "distinct_songs"))
		t.distinct_artists = maxi(0, DtoUtil.i(d, "distinct_artists"))
		t.ranked_submissions = maxi(0, DtoUtil.i(d, "ranked_submissions"))
		t.full_combos = maxi(0, DtoUtil.i(d, "full_combos"))
		t.perfect_plays = maxi(0, DtoUtil.i(d, "perfect_plays"))
		t.s_grades = maxi(0, DtoUtil.i(d, "s_grades"))
		t.best_combo = maxi(0, DtoUtil.i(d, "best_combo"))
		return t

class ProgressionState:
	var user_id: String = ""
	var xp: int = 0
	var level: int = 1
	var rank: String = ProgressionDTO.RANK_ROOKIE
	var stars: int = 0
	var totals: ProgressionTotals = ProgressionTotals.new()
	var updated_at: String = ""

	static func from_dict(d: Dictionary) -> ProgressionState:
		var s := ProgressionState.new()
		s.user_id = DtoUtil.s(d, "user_id")
		s.xp = maxi(0, DtoUtil.i(d, "xp"))
		s.level = clampi(DtoUtil.i(d, "level", 1), 1, ProgressionDTO.MAX_LEVEL)
		s.rank = DtoUtil.s(d, "rank", ProgressionDTO.RANK_ROOKIE)
		s.stars = maxi(0, DtoUtil.i(d, "stars"))
		s.totals = ProgressionTotals.from_dict(DtoUtil.obj(d, "totals"))
		s.updated_at = DtoUtil.s(d, "updated_at")
		return s

class SongStarRecord:
	var song_id: String = ""
	var difficulty: String = ""
	var stars: int = 0
	var updated_at: String = ""

	static func from_dict(d: Dictionary) -> SongStarRecord:
		var r := SongStarRecord.new()
		r.song_id = DtoUtil.s(d, "song_id")
		r.difficulty = DtoUtil.s(d, "difficulty")
		r.stars = clampi(DtoUtil.i(d, "stars"), 0, ProgressionDTO.MAX_STARS_PER_CHART)
		r.updated_at = DtoUtil.s(d, "updated_at")
		return r

class Achievement:
	var code: String = ""
	var title: String = ""
	var description: String = ""
	var category: String = "milestone"
	var unlock_kind: String = "first_play"
	var threshold: int = 1
	var reward_xp: int = 0

	static func from_dict(d: Dictionary) -> Achievement:
		var a := Achievement.new()
		a.code = DtoUtil.s(d, "code")
		a.title = DtoUtil.s(d, "title")
		a.description = DtoUtil.s(d, "description")
		a.category = DtoUtil.s(d, "category", "milestone")
		a.unlock_kind = DtoUtil.s(d, "unlock_kind", "first_play")
		a.threshold = maxi(1, DtoUtil.i(d, "threshold", 1))
		a.reward_xp = maxi(0, DtoUtil.i(d, "reward_xp"))
		return a

class AchievementProgress:
	var code: String = ""
	var title: String = ""
	var description: String = ""
	var category: String = "milestone"
	var unlocked: bool = false
	var unlocked_at: String = ""   # "" when null
	var progress: int = 0
	var target: int = 1

	static func from_dict(d: Dictionary) -> AchievementProgress:
		var a := AchievementProgress.new()
		a.code = DtoUtil.s(d, "code")
		a.title = DtoUtil.s(d, "title")
		a.description = DtoUtil.s(d, "description")
		a.category = DtoUtil.s(d, "category", "milestone")
		a.unlocked = DtoUtil.b(d, "unlocked")
		a.unlocked_at = DtoUtil.sn(d, "unlocked_at")
		a.progress = maxi(0, DtoUtil.i(d, "progress"))
		a.target = maxi(1, DtoUtil.i(d, "target", 1))
		return a

	# 0..1 completion fraction (for a progress bar).
	func ratio() -> float:
		return clampf(float(progress) / float(maxi(1, target)), 0.0, 1.0)

class AchievementUnlock:
	var code: String = ""
	var title: String = ""
	var category: String = "milestone"
	var reward_xp: int = 0
	var unlocked_at: String = ""

	static func from_dict(d: Dictionary) -> AchievementUnlock:
		var a := AchievementUnlock.new()
		a.code = DtoUtil.s(d, "code")
		a.title = DtoUtil.s(d, "title")
		a.category = DtoUtil.s(d, "category", "milestone")
		a.reward_xp = maxi(0, DtoUtil.i(d, "reward_xp"))
		a.unlocked_at = DtoUtil.s(d, "unlocked_at")
		return a

class Challenge:
	var id: String = ""
	var period: String = "daily"
	var period_key: String = ""
	var kind: String = "play_songs"
	var title: String = ""
	var description: String = ""
	var target: int = 1
	var params: Dictionary = {}
	var reward_xp: int = 0
	var reward_badge: String = ""   # "" when null
	var starts_at: String = ""
	var ends_at: String = ""

	static func from_dict(d: Dictionary) -> Challenge:
		var c := Challenge.new()
		c.id = DtoUtil.s(d, "id")
		c.period = DtoUtil.s(d, "period", "daily")
		c.period_key = DtoUtil.s(d, "period_key")
		c.kind = DtoUtil.s(d, "kind", "play_songs")
		c.title = DtoUtil.s(d, "title")
		c.description = DtoUtil.s(d, "description")
		c.target = maxi(1, DtoUtil.i(d, "target", 1))
		c.params = DtoUtil.obj(d, "params")
		c.reward_xp = maxi(0, DtoUtil.i(d, "reward_xp"))
		c.reward_badge = DtoUtil.sn(d, "reward_badge")
		c.starts_at = DtoUtil.s(d, "starts_at")
		c.ends_at = DtoUtil.s(d, "ends_at")
		return c

class ChallengeProgress:
	var challenge: Challenge = null
	var status: String = "active"
	var progress: int = 0
	var target: int = 1
	var completed_at: String = ""   # "" when null
	var reward_claimed: bool = false

	static func from_dict(d: Dictionary) -> ChallengeProgress:
		var c := ChallengeProgress.new()
		c.challenge = Challenge.from_dict(DtoUtil.obj(d, "challenge"))
		c.status = DtoUtil.s(d, "status", "active")
		c.progress = maxi(0, DtoUtil.i(d, "progress"))
		c.target = maxi(1, DtoUtil.i(d, "target", 1))
		c.completed_at = DtoUtil.sn(d, "completed_at")
		c.reward_claimed = DtoUtil.b(d, "reward_claimed")
		return c

	func ratio() -> float:
		return clampf(float(progress) / float(maxi(1, target)), 0.0, 1.0)

class ChallengeAdvance:
	var challenge_id: String = ""
	var period: String = "daily"
	var progress: int = 0
	var target: int = 1
	var completed: bool = false
	var reward_xp: int = 0

	static func from_dict(d: Dictionary) -> ChallengeAdvance:
		var a := ChallengeAdvance.new()
		a.challenge_id = DtoUtil.s(d, "challenge_id")
		a.period = DtoUtil.s(d, "period", "daily")
		a.progress = maxi(0, DtoUtil.i(d, "progress"))
		a.target = maxi(1, DtoUtil.i(d, "target", 1))
		a.completed = DtoUtil.b(d, "completed")
		a.reward_xp = maxi(0, DtoUtil.i(d, "reward_xp"))
		return a

class XpBreakdown:
	var base: int = 0
	var accuracy_bonus: int = 0
	var full_combo_bonus: int = 0
	var perfect_play_bonus: int = 0
	var first_clear_bonus: int = 0
	var achievement_bonus: int = 0
	var challenge_bonus: int = 0
	var multiplier: String = "full"   # "full" | "replay"
	var total: int = 0

	static func from_dict(d: Dictionary) -> XpBreakdown:
		var b := XpBreakdown.new()
		b.base = maxi(0, DtoUtil.i(d, "base"))
		b.accuracy_bonus = maxi(0, DtoUtil.i(d, "accuracy_bonus"))
		b.full_combo_bonus = maxi(0, DtoUtil.i(d, "full_combo_bonus"))
		b.perfect_play_bonus = maxi(0, DtoUtil.i(d, "perfect_play_bonus"))
		b.first_clear_bonus = maxi(0, DtoUtil.i(d, "first_clear_bonus"))
		b.achievement_bonus = maxi(0, DtoUtil.i(d, "achievement_bonus"))
		b.challenge_bonus = maxi(0, DtoUtil.i(d, "challenge_bonus"))
		b.multiplier = DtoUtil.s(d, "multiplier", "full")
		b.total = maxi(0, DtoUtil.i(d, "total"))
		return b

# THE AWARD RESULT echoed back to the results screen after an ACCEPTED ranked
# submission (SPEC §4 "XP, stars, animated rank progression"). READ-ONLY: the
# client renders it; the server computed + persisted it (idempotent per
# submission_id). A duplicate replay returns `duplicate: true` with unchanged
# state.
class ProgressionAwardResult:
	var submission_id: String = ""
	var duplicate: bool = false
	var xp_awarded: int = 0
	var xp_breakdown: XpBreakdown = null
	var leveled_up: bool = false
	var previous_level: int = 1
	var new_level: int = 1
	var rank_changed: bool = false
	var previous_rank: String = ProgressionDTO.RANK_ROOKIE
	var new_rank: String = ProgressionDTO.RANK_ROOKIE
	var stars_delta: int = 0
	var chart_stars: int = 0
	var state: ProgressionState = null
	var achievements_unlocked: Array = []   # AchievementUnlock[]
	var challenges_advanced: Array = []      # ChallengeAdvance[]

	static func from_dict(d: Dictionary) -> ProgressionAwardResult:
		var r := ProgressionAwardResult.new()
		r.submission_id = DtoUtil.s(d, "submission_id")
		r.duplicate = DtoUtil.b(d, "duplicate")
		r.xp_awarded = maxi(0, DtoUtil.i(d, "xp_awarded"))
		r.xp_breakdown = XpBreakdown.from_dict(DtoUtil.obj(d, "xp_breakdown"))
		r.leveled_up = DtoUtil.b(d, "leveled_up")
		r.previous_level = clampi(DtoUtil.i(d, "previous_level", 1), 1, ProgressionDTO.MAX_LEVEL)
		r.new_level = clampi(DtoUtil.i(d, "new_level", 1), 1, ProgressionDTO.MAX_LEVEL)
		r.rank_changed = DtoUtil.b(d, "rank_changed")
		r.previous_rank = DtoUtil.s(d, "previous_rank", ProgressionDTO.RANK_ROOKIE)
		r.new_rank = DtoUtil.s(d, "new_rank", ProgressionDTO.RANK_ROOKIE)
		r.stars_delta = clampi(DtoUtil.i(d, "stars_delta"), 0, ProgressionDTO.MAX_STARS_PER_CHART)
		r.chart_stars = clampi(DtoUtil.i(d, "chart_stars"), 0, ProgressionDTO.MAX_STARS_PER_CHART)
		r.state = ProgressionState.from_dict(DtoUtil.obj(d, "state"))
		r.achievements_unlocked = ProgressionDTO._list(DtoUtil.arr(d, "achievements_unlocked"), ProgressionDTO.AchievementUnlock)
		r.challenges_advanced = ProgressionDTO._list(DtoUtil.arr(d, "challenges_advanced"), ProgressionDTO.ChallengeAdvance)
		return r

# ---- Response wrappers (GET endpoints) ------------------------------------

class ProgressionResponse:
	var state: ProgressionState = null
	var level_xp_floor: int = 0
	var next_level_xp: int = -1   # -1 when null (max level)
	var xp_into_level: int = 0
	var xp_for_level: int = 0
	var song_stars: Array = []     # SongStarRecord[]

	static func from_dict(d: Dictionary) -> ProgressionResponse:
		var r := ProgressionResponse.new()
		r.state = ProgressionState.from_dict(DtoUtil.obj(d, "state"))
		r.level_xp_floor = maxi(0, DtoUtil.i(d, "level_xp_floor"))
		r.next_level_xp = DtoUtil.i(d, "next_level_xp", -1) if DtoUtil.has_value(d, "next_level_xp") else -1
		r.xp_into_level = maxi(0, DtoUtil.i(d, "xp_into_level"))
		r.xp_for_level = maxi(0, DtoUtil.i(d, "xp_for_level"))
		r.song_stars = ProgressionDTO._list(DtoUtil.arr(d, "song_stars"), ProgressionDTO.SongStarRecord)
		return r

class AchievementsResponse:
	var unlocked_count: int = 0
	var total_count: int = 0
	var achievements: Array = []   # AchievementProgress[]
	var catalog: Array = []         # Achievement[]

	static func from_dict(d: Dictionary) -> AchievementsResponse:
		var r := AchievementsResponse.new()
		r.unlocked_count = maxi(0, DtoUtil.i(d, "unlocked_count"))
		r.total_count = maxi(0, DtoUtil.i(d, "total_count"))
		r.achievements = ProgressionDTO._list(DtoUtil.arr(d, "achievements"), ProgressionDTO.AchievementProgress)
		r.catalog = ProgressionDTO._list(DtoUtil.arr(d, "catalog"), ProgressionDTO.Achievement)
		return r

class ChallengesResponse:
	var server_time: String = ""
	var daily: Array = []    # ChallengeProgress[]
	var weekly: Array = []   # ChallengeProgress[]

	static func from_dict(d: Dictionary) -> ChallengesResponse:
		var r := ChallengesResponse.new()
		r.server_time = DtoUtil.s(d, "server_time")
		r.daily = ProgressionDTO._list(DtoUtil.arr(d, "daily"), ProgressionDTO.ChallengeProgress)
		r.weekly = ProgressionDTO._list(DtoUtil.arr(d, "weekly"), ProgressionDTO.ChallengeProgress)
		return r

# Map an array of dicts through a mirror class's static from_dict.
static func _list(items: Array, mirror) -> Array:
	var out: Array = []
	for it in items:
		if it is Dictionary:
			out.append(mirror.from_dict(it))
	return out
