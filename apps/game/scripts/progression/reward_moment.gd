# ProgressionRewardMoment — the PURE mapping from a server `ProgressionAwardResult`
# to the ordered list of "reward moments" the results screen celebrates (SPEC §3
# "animated rank progression, rewarding personal-best moments", SPEC §4 "XP,
# stars", SPEC §9 progression). Each moment is one tasteful beat in the reward
# sequence: XP gained → stars → level-up → rank-up → achievements → challenges.
#
# READ-ONLY and server-authoritative: this computes NOTHING about progression —
# it only re-shapes what the server already decided (the award rides back inside
# the accepted submit_score response; ProgressionService.parse_award parses it).
# A flagged submission carries no award and produces no moments; a duplicate
# replay produces a single honest "already counted" note and awards nothing (no
# pay-to-win, no fabricated rewards — SPEC §9/§16).
#
# The mapping is split out from the overlay's animation so it is fully testable
# headlessly (reward_moment_test.gd): the overlay renders exactly this list.
class_name ProgressionRewardMoment
extends RefCounted

# Moment kinds (the celebration beats, in sequence order).
const KIND_XP := "xp"
const KIND_STARS := "stars"
const KIND_LEVEL_UP := "level_up"
const KIND_RANK_UP := "rank_up"
const KIND_ACHIEVEMENT := "achievement"
const KIND_CHALLENGE := "challenge"
const KIND_INFO := "info"

# Tone → drives the accent colour the overlay uses (kept as a string so the
# mapping stays pure/testable and the colour lookup lives in the UI layer).
const TONE_XP := "xp"
const TONE_STAR := "star"
const TONE_LEVEL := "level"
const TONE_RANK := "rank"
const TONE_ACHIEVEMENT := "achievement"
const TONE_CHALLENGE := "challenge"
const TONE_INFO := "info"

var kind: String = KIND_INFO
var title: String = ""
var detail: String = ""
var value: int = 0          # the headline number (xp, stars, level, …); 0 = none
var tone: String = TONE_INFO
var stars_total: int = 0    # for KIND_STARS: the out-of-N (so the UI draws N pips)

func _init(p_kind: String = KIND_INFO, p_title: String = "", p_detail: String = "",
		p_value: int = 0, p_tone: String = TONE_INFO, p_stars_total: int = 0) -> void:
	kind = p_kind
	title = p_title
	detail = p_detail
	value = p_value
	tone = p_tone
	stars_total = p_stars_total

# Build the ordered reward sequence for an award (null/empty → []). This is the
# single source of truth the overlay renders and the test asserts.
#
# `award` is a ProgressionDTO.ProgressionAwardResult (duck-typed to avoid a hard
# static dependency so a test can pass a parsed fixture).
static func from_award(award) -> Array:
	var moments: Array = []
	if award == null:
		return moments

	# A duplicate replay (idempotent re-submit) awards nothing — say so honestly,
	# never a fake reward (SPEC §16 duplicate prevention).
	if award.duplicate:
		moments.append(ProgressionRewardMoment.new(
			KIND_INFO, "Replay", "Progress already counted for this run — no new rewards.",
			0, TONE_INFO))
		return moments

	# 1. XP gained (the base beat). Suppress a zero award (e.g. an accepted but
	#    non-awarding edge) so we never show an empty "+0 XP".
	if award.xp_awarded > 0:
		moments.append(ProgressionRewardMoment.new(
			KIND_XP, "XP Earned", _xp_detail(award), award.xp_awarded, TONE_XP))

	# 2. Stars on this chart (SPEC §9). Only when the run improved the chart's
	#    best star count (stars_delta > 0).
	if award.stars_delta > 0:
		var total := ProgressionDTO.MAX_STARS_PER_CHART
		moments.append(ProgressionRewardMoment.new(
			KIND_STARS,
			("New Stars" if award.chart_stars < total else "Full Stars"),
			"+%d on this chart" % award.stars_delta,
			award.chart_stars, TONE_STAR, total))

	# 3. Level up (animated level progression — SPEC §3).
	if award.leveled_up:
		moments.append(ProgressionRewardMoment.new(
			KIND_LEVEL_UP, "Level Up!",
			"Level %d → %d" % [award.previous_level, award.new_level],
			award.new_level, TONE_LEVEL))

	# 4. Rank up (the biggest beat — a new tier on the ladder).
	if award.rank_changed:
		moments.append(ProgressionRewardMoment.new(
			KIND_RANK_UP, "New Rank: %s" % String(award.new_rank).capitalize(),
			"%s → %s" % [String(award.previous_rank).capitalize(), String(award.new_rank).capitalize()],
			0, TONE_RANK))

	# 5. Achievements unlocked (one moment each, in server order).
	for a in award.achievements_unlocked:
		moments.append(ProgressionRewardMoment.new(
			KIND_ACHIEVEMENT, "Achievement: %s" % a.title,
			ProgressionUi.category_label(a.category),
			a.reward_xp, TONE_ACHIEVEMENT))

	# 6. Challenges COMPLETED by this run (advanced-but-not-complete stays quiet;
	#    the challenges screen shows ongoing progress).
	for c in award.challenges_advanced:
		if c.completed:
			moments.append(ProgressionRewardMoment.new(
				KIND_CHALLENGE, "Challenge Complete",
				"%s challenge cleared" % String(c.period).capitalize(),
				c.reward_xp, TONE_CHALLENGE))

	return moments

# A compact breakdown string for the XP moment ("base + combo + first-clear…"),
# read straight from the server breakdown. Empty bonuses are omitted.
static func _xp_detail(award) -> String:
	var b = award.xp_breakdown
	if b == null:
		return ""
	var parts: Array = []
	if b.full_combo_bonus > 0:
		parts.append("full combo +%d" % b.full_combo_bonus)
	if b.perfect_play_bonus > 0:
		parts.append("perfect +%d" % b.perfect_play_bonus)
	if b.first_clear_bonus > 0:
		parts.append("first clear +%d" % b.first_clear_bonus)
	if b.accuracy_bonus > 0:
		parts.append("accuracy +%d" % b.accuracy_bonus)
	if String(b.multiplier) == "replay":
		parts.append("replay rate")
	if parts.is_empty():
		return ""
	return "  ·  ".join(parts)
