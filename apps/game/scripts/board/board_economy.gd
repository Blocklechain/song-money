# BoardEconomy — pure reward/cost rules for the board game (World Board §5/§7/§14).
#
# Keeps board COINS + DICE strictly separate from the existing upload/unlock token
# economy ([[songmoney-rhythm-game]] Economy autoload is untouched). All math is
# pure and server-mirrorable; the server remains authoritative for persistent
# grants (§20), this computes the same numbers for display + offline play.
class_name BoardEconomy
extends RefCounted

# Dice earned from a completed song (§5). Grade REPLACES the base; first-completion
# and full-combo stack. The all-perfect tier ("S+") folds in the perfect bonus
# rather than stacking it, matching the spec's worked example:
#   S+ + full combo + first completion = 10 + 3 + 2 = 15.
# Players who struggle still earn the completion floor (3).
static func dice_for_result(grade: String, perfect_play: bool, full_combo: bool,
		first_completion: bool) -> Dictionary:
	var base := 3
	if perfect_play:
		base = 10                      # S+ tier (all-PERFECT)
	else:
		match grade:
			"S": base = 7
			"A": base = 5
			"B": base = 4
			_: base = 3                # C / D / completion
	var first_bonus := 2 if first_completion else 0
	var combo_bonus := 3 if full_combo else 0
	return {
		"base": base,
		"first": first_bonus,
		"full_combo": combo_bonus,
		"total": base + first_bonus + combo_bonus,
	}

# Emblade's Challenge payout — deliberately large, since these are full (often
# long) tracks: coins fund the next monument tier and dice keep the board moving.
# Scales with the song's length (seconds) and the grade earned. First clear pays a
# completion bonus on top. Returns {coins, dice, card_unlocked, duration_s}.
#   grade S+ ≈ A 4-minute first clear → ~2600 coins + ~40 dice.
static func emblade_challenge_reward(grade: String, perfect_play: bool,
		full_combo: bool, duration_s: float, first_clear: bool) -> Dictionary:
	var secs := clampf(duration_s, 20.0, 360.0)
	var grade_mult := 1.0
	if perfect_play:
		grade_mult = 1.6
	else:
		match grade:
			"S": grade_mult = 1.4
			"A": grade_mult = 1.2
			"B": grade_mult = 1.05
			"C": grade_mult = 0.9
			_: grade_mult = 0.75
	# Base scales with length: ~10 coins & ~0.14 dice per second, before grade.
	var coins := int(round((300.0 + secs * 10.0) * grade_mult))
	var dice := int(round((6.0 + secs * 0.14) * grade_mult))
	if full_combo:
		coins += 400
		dice += 6
	if first_clear:
		coins += 500
		dice += 10
	return {"coins": coins, "dice": dice, "card_unlocked": true, "duration_s": secs}

# Replaying an owned card (Emblade or a generated-song card) from the collection
# pays again — generously the first few times, then tapering so it can't be farmed
# forever. `play_count` is how many times this card was ALREADY played.
static func card_replay_reward(play_count: int, duration_s: float) -> Dictionary:
	var secs := clampf(duration_s, 20.0, 360.0)
	var taper := 1.0 / (1.0 + 0.5 * float(maxi(0, play_count)))   # 1, .67, .5, .4 …
	var coins := int(round((150.0 + secs * 4.0) * taper))
	var dice := int(round((3.0 + secs * 0.06) * taper))
	return {"coins": coins, "dice": maxi(1, dice)}

# Coins granted by landing on a tile, at the roll's reward multiplier (§3: the
# multiplier scales eligible LANDING rewards). 0 for tiles that pay no coins.
# Landing payouts (§3). Tuned generous so a board builds out without a grind —
# roughly +20% over the original table so coins keep pace with upgrade costs.
const TILE_COINS := {
	"coins_small": 60, "coins_medium": 180, "coins_large": 480, "jackpot": 1800,
	"treasure": 720, "bonus": 240, "rest": 30,
}

static func coin_reward(tile_type: String, multiplier: int = 1) -> int:
	return int(TILE_COINS.get(tile_type, 0)) * maxi(1, multiplier)

# Dice granted by landing on a dice tile, scaled by the multiplier.
static func dice_tile_reward(multiplier: int = 1) -> int:
	return 1 * maxi(1, multiplier)

# Coin cost to upgrade a landmark one stage; -1 if already maxed.
static func landmark_upgrade_cost(def: BoardModel.LandmarkDef, current_level: int) -> int:
	if def == null or current_level >= def.max_level:
		return -1
	return def.upgrade_cost(current_level)

# Total coins to take a landmark from its current level to fully maxed.
static func landmark_remaining_cost(def: BoardModel.LandmarkDef, current_level: int) -> int:
	if def == null:
		return 0
	var total := 0
	for lvl in range(current_level, def.max_level):
		total += def.upgrade_cost(lvl)
	return total

# A board completes when every landmark is maxed AND the final rhythm challenge
# is cleared (§7). `landmark_levels` maps landmark id → current level.
static func is_board_complete(board: BoardModel.Board, landmark_levels: Dictionary,
		final_challenge_done: bool) -> bool:
	if board == null:
		return false
	for lm in board.landmarks:
		var def := lm as BoardModel.LandmarkDef
		if int(landmark_levels.get(def.id, 0)) < def.max_level:
			return false
	return final_challenge_done

# Board completion as 0..1 for a progress meter: landmark stages built out of the
# total stages across all landmarks (the final-challenge gate is shown separately).
static func completion_fraction(board: BoardModel.Board, landmark_levels: Dictionary) -> float:
	if board == null or board.landmarks.is_empty():
		return 0.0
	var built := 0
	var total := 0
	for lm in board.landmarks:
		var def := lm as BoardModel.LandmarkDef
		total += def.max_level
		built += clampi(int(landmark_levels.get(def.id, 0)), 0, def.max_level)
	return float(built) / float(maxi(1, total))
