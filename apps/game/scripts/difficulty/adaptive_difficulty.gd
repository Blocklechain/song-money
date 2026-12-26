# AdaptiveDifficulty — the pure, server-informed skill model that makes CASUAL
# play adapt to the player (SPEC §9 difficulty scaling; design: docs/design/
# world-tour-meta.md §3.8). No tree, no clock, no IO — fully unit-testable.
#
# It does three things:
#   1. Tracks a rolling SKILL estimate in [0,1] from finished attempts
#      (accuracy blended with clear/full-combo), so one bad song doesn't tank it.
#   2. Recommends an ASSIST level (JudgmentWindows tier) and a chart DIFFICULTY
#      from that skill — easing for strugglers, strict for the skilled.
#   3. Provides an in-song DIRECTOR that watches judgments live and, when the
#      player is clearly struggling, suggests easing the windows further — a
#      one-way rubber band (it never makes a song HARDER mid-play).
#
# Ranked play never uses this (leaderboard integrity): it always runs at assist 0.
class_name AdaptiveDifficulty
extends RefCounted

# Skill starts mid-scale so a brand-new player gets a gentle, not punishing, start.
const DEFAULT_SKILL := 0.5
# How fast skill tracks the latest attempt (EWMA weight on the new sample).
const LEARN_RATE := 0.34

# --- Skill update ----------------------------------------------------------

# A single attempt's performance in [0,1] from its results summary
# ({accuracy 0..100, full_combo, grade}). Accuracy dominates; a full combo and a
# high grade nudge it up so "cleared cleanly" reads as strong.
static func performance_of(accuracy: float, full_combo: bool, grade: String) -> float:
	var p: float = clampf(accuracy / 100.0, 0.0, 1.0)
	if full_combo:
		p = minf(1.0, p + 0.05)
	match grade:
		"S":
			p = minf(1.0, p + 0.04)
		"A":
			p = minf(1.0, p + 0.02)
		"D", "F":
			p = maxf(0.0, p - 0.03)
	return p

# New skill after folding in one attempt (EWMA). Pure.
static func updated_skill(skill: float, accuracy: float, full_combo: bool, grade: String) -> float:
	var p := performance_of(accuracy, full_combo, grade)
	return clampf(lerpf(skill, p, LEARN_RATE), 0.0, 1.0)

# --- Recommendations -------------------------------------------------------

# Recommended assist level (0 Strict … 4 Beginner) for CASUAL play given skill.
# Lower skill → more help. Tuned so most new/struggling players land on a clearly
# forgiving tier (the "too hard" fix) and strong players converge toward Normal.
static func recommend_assist(skill: float) -> int:
	if skill < 0.35:
		return 3 # Easy
	if skill < 0.50:
		return 2 # Relaxed
	if skill < 0.72:
		return 1 # Normal
	return 1 # strong casual players still get the gentle Normal default, not Strict

# Recommended chart difficulty ("easy"/"medium"/"hard") for song pick / tour gigs.
static func recommend_difficulty(skill: float) -> String:
	if skill < 0.45:
		return "easy"
	if skill < 0.75:
		return "medium"
	return "hard"

# --- In-song struggle director ---------------------------------------------
# Watches judgments and suggests easing when recent play is going badly. One-way:
# it only ever EASES, at most MAX_BUMPS times per song, with a cooldown so a
# single rough patch doesn't over-correct.
class Director extends RefCounted:
	const WINDOW := 16          # judgments considered "recent"
	const STRUGGLE_RATE := 0.45 # miss+none share in the window that triggers a bump
	const COOLDOWN := 12        # judgments between bumps
	const MAX_BUMPS := 2        # most eases a single song may apply

	var _recent: Array[bool] = []  # true == a "bad" judgment (miss/none)
	var _bumps := 0
	var _since_bump := COOLDOWN

	# Feed one judgment (JudgmentWindows.Judgment int). Returns +1 when the player
	# should be eased one tier right now, else 0.
	func observe(judgment: int) -> int:
		_since_bump += 1
		var bad := judgment == JudgmentWindows.Judgment.MISS or judgment == JudgmentWindows.Judgment.NONE
		_recent.append(bad)
		if _recent.size() > WINDOW:
			_recent.pop_front()
		if _bumps >= MAX_BUMPS or _since_bump < COOLDOWN or _recent.size() < WINDOW:
			return 0
		var bad_count := 0
		for b in _recent:
			if b:
				bad_count += 1
		if float(bad_count) / float(_recent.size()) >= STRUGGLE_RATE:
			_bumps += 1
			_since_bump = 0
			_recent.clear() # reset the window so the next bump needs fresh evidence
			return 1
		return 0

	func bumps_applied() -> int:
		return _bumps

static func new_director() -> Director:
	return Director.new()
