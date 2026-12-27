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

# Coins granted by landing on a tile, at the roll's reward multiplier (§3: the
# multiplier scales eligible LANDING rewards). 0 for tiles that pay no coins.
const TILE_COINS := {
	"coins_small": 50, "coins_medium": 150, "coins_large": 400, "jackpot": 1500,
	"treasure": 600, "bonus": 200, "rest": 25,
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
