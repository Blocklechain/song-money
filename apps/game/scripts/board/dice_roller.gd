# DiceRoller — two-six-sided-dice roll math for board movement (World Board §3).
#
# Movement distance = the dice SUM (2..12). Multipliers (x1..x20) spend more dice
# charges and multiply eligible LANDING rewards — never the movement distance.
# Doubles (d1 == d2) grant a transparent bonus.
#
# Offline/tests use this deterministic seed+nonce roller (built on TourRoll's
# overflow-safe mulberry32). For PERSISTENT rewards the roll is server-
# authoritative: the client substitutes the server's dice values and never grants
# itself dice/coins from a local roll (§3/§20). This stays a valid, deterministic
# roller for prediction + offline play.
class_name DiceRoller
extends RefCounted

# Multiplier → dice charges consumed (§3). Higher tiers unlock gradually.
const MULTIPLIER_COST := {1: 1, 2: 2, 3: 3, 5: 5, 10: 10, 20: 20}

# Deterministic 2d6 roll. Returns {d1, d2, sum, doubles}.
static func roll(seed: int, nonce: int) -> Dictionary:
	var mixed := ((seed & TourRoll.MASK) ^ TourRoll._imul(nonce, 0x9E3779B1)) & TourRoll.MASK
	var st := TourRoll.seed_state(mixed)
	var d1 := 1 + int(floor(TourRoll.next_(st) * 6.0))
	var d2 := 1 + int(floor(TourRoll.next_(st) * 6.0))
	return {"d1": d1, "d2": d2, "sum": d1 + d2, "doubles": d1 == d2}

# Dice charges a given multiplier costs (1 for an unknown/invalid multiplier).
static func charges_for(multiplier: int) -> int:
	return int(MULTIPLIER_COST.get(multiplier, 1))

# Whether the player can afford a roll at this multiplier.
static func can_roll(dice_balance: int, multiplier: int) -> bool:
	return dice_balance >= charges_for(multiplier)

# Valid multipliers unlocked at a given player level (gradual unlock, §3).
static func unlocked_multipliers(player_level: int) -> Array:
	var out: Array = [1]
	if player_level >= 2: out.append(2)
	if player_level >= 4: out.append(3)
	if player_level >= 7: out.append(5)
	if player_level >= 12: out.append(10)
	if player_level >= 20: out.append(20)
	return out
