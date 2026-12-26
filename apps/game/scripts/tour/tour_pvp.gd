# TourPvp — pure helpers for async PvP-lite display (docs/design/world-tour-
# meta.md §3.5). The authoritative win/loss + coop totals are decided server-side
# (migration 0011 RPCs); these just format them for the board HUD. Pure + tested.
class_name TourPvp
extends RefCounted

# Did the player's (server-verified) score beat the challenge target?
static func beat(player_score: int, target: int) -> bool:
	return player_score >= target

# Signed margin vs the target (positive = ahead).
static func margin(player_score: int, target: int) -> int:
	return player_score - target

# Co-op meter fill fraction in [0,1].
static func coop_percent(progress: int, target: int) -> float:
	return clampf(float(progress) / maxf(1.0, float(target)), 0.0, 1.0)

static func coop_complete(progress: int, target: int) -> bool:
	return progress >= maxi(1, target)

# A short human label for an attempt result dict ({won,target,score}).
static func attempt_label(result: Dictionary) -> String:
	var score := int(result.get("score", 0))
	var target := int(result.get("target", 0))
	if bool(result.get("won", false)):
		return "You win by %s!" % _commas(score - target)
	return "%s short — try again" % _commas(target - score)

static func _commas(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	var c := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		c += 1
		if c % 3 == 0 and i > 0:
			out = "," + out
	return out
