# BoardState — the live, authoritative player state ON a board (World Board loop):
# position, dice, coins, landmark levels, completion. Pure and tree-free so the
# whole loop (roll → move → land → reward → upgrade → complete) is unit-testable.
#
# The SERVER remains authoritative for persistent dice/coins/rewards (§20); this
# computes the same numbers for offline play + optimistic UI and serialises to
# user:// via BoardStore. Board coins/dice are SEPARATE from the upload/unlock
# token economy.
class_name BoardState
extends RefCounted

# A fresh player starts with a small dice grant so the loop is immediately
# playable; thereafter dice come primarily from rhythm performance (§1/§5).
const STARTING_DICE := 14

var board: BoardModel.Board = null
var position: int = 0
var dice: int = 0
var coins: int = 0
var landmark_levels: Dictionary = {}     # landmark_id → level (0..max_level)
var final_challenge_done: bool = false
var completed_board_ids: Array = []
var roll_nonce: int = 0                   # bumped per roll (dedupe / determinism)
# Player character (token) cosmetics — changeable via unlocks (§ player identity).
var selected_skin: String = "orb"
var unlocked_skins: Array = ["orb"]
var selected_dice: String = "standard"
var unlocked_dice: Array = ["standard"]
# Card collection — songs the player owns and can replay from the Collection for
# coins/dice. Emblade cards unlock by beating their challenge; generated-song cards
# unlock from card packs. card_plays tracks replays (for the reward taper).
var owned_cards: Array = []               # Array[String] card/song ids
var card_plays: Dictionary = {}           # card_id → times replayed
var card_packs: int = 0                   # unopened card packs
# Play-song tokens — the energy gate on playing a song for dice/rewards (Emblade
# challenges + card replays). Capped at MAX; when it hits 0 the player refills to
# full by watching a rewarded ad (RewardedAds). Starts full so the loop is
# immediately playable.
const MAX_PLAY_TOKENS := 5
var play_tokens: int = MAX_PLAY_TOKENS

func _init(b: BoardModel.Board = null) -> void:
	if b != null:
		set_board(b)

# Bind a board, seeding any missing landmark levels to 0. Keeps existing levels
# (so reloading a saved state does not wipe progress).
func set_board(b: BoardModel.Board) -> void:
	board = b
	for lm in b.landmarks:
		var id := (lm as BoardModel.LandmarkDef).id
		if not landmark_levels.has(id):
			landmark_levels[id] = 0

static func new_player(b: BoardModel.Board) -> BoardState:
	var s := BoardState.new(b)
	s.dice = STARTING_DICE
	return s

func current_tile() -> BoardModel.TileDef:
	return board.tile_at(position)

func can_roll(multiplier: int = 1) -> bool:
	return board != null and DiceRoller.can_roll(dice, multiplier)

# Roll 2d6 and advance (looping). Spends the multiplier's dice charges and bumps
# the nonce. Returns the movement plan (empty {} if unaffordable); the landing
# reward is applied separately via grant_landing() so the UI can animate the hops
# first, then credit on arrival.
func roll(multiplier: int = 1) -> Dictionary:
	if not can_roll(multiplier):
		return {}
	roll_nonce += 1
	var charges := DiceRoller.charges_for(multiplier)
	dice -= charges
	var r := DiceRoller.roll(board.generation_seed, roll_nonce)
	var from := position
	position = (from + int(r.sum)) % board.tile_count
	return {
		"from": from, "to": position, "steps": int(r.sum),
		"d1": int(r.d1), "d2": int(r.d2), "sum": int(r.sum),
		"doubles": bool(r.doubles), "charges": charges, "multiplier": multiplier,
	}

# Split roll for the 3D-dice UI: spend the dice charges + bump the nonce here
# (authoritative economy), then let real physics dice decide the pips and feed the
# sum to apply_steps(). Keeps the charge spend exact while the dice are "real".
func spend_roll(multiplier: int = 1) -> bool:
	if not can_roll(multiplier):
		return false
	roll_nonce += 1
	dice -= DiceRoller.charges_for(multiplier)
	return true

# Advance the token `steps` tiles (looping). Returns the movement plan; the landing
# reward is applied separately via grant_landing().
func apply_steps(steps: int) -> Dictionary:
	var from := position
	position = (from + maxi(0, steps)) % board.tile_count
	return {"from": from, "to": position, "steps": maxi(0, steps)}

# --- character skins ---------------------------------------------------------
func is_skin_unlocked(id: String) -> bool:
	return unlocked_skins.has(id)

func unlock_skin(id: String) -> bool:
	if not unlocked_skins.has(id):
		unlocked_skins.append(id)
		return true
	return false

func select_skin(id: String) -> bool:
	if is_skin_unlocked(id):
		selected_skin = id
		return true
	return false

func is_dice_unlocked(id: String) -> bool:
	return unlocked_dice.has(id)

func unlock_dice(id: String) -> bool:
	if not unlocked_dice.has(id):
		unlocked_dice.append(id)
		return true
	return false

func select_dice(id: String) -> bool:
	if is_dice_unlocked(id):
		selected_dice = id
		return true
	return false

# --- card collection ---------------------------------------------------------
func owns_card(id: String) -> bool:
	return owned_cards.has(id)

# Add a card to the collection. Returns true if it was newly unlocked.
func unlock_card(id: String) -> bool:
	if id == "" or owned_cards.has(id):
		return false
	owned_cards.append(id)
	return true

func card_play_count(id: String) -> int:
	return int(card_plays.get(id, 0))

# Record a replay of an owned card (bumps its play count for the reward taper).
func note_card_play(id: String) -> void:
	card_plays[id] = card_play_count(id) + 1

func grant_packs(n: int) -> void:
	card_packs = maxi(0, card_packs + n)

# Spend one pack. Returns true if one was available (the caller then rolls its
# contents via CardPacks and unlock_card()s each result).
func spend_pack() -> bool:
	if card_packs <= 0:
		return false
	card_packs -= 1
	return true

# --- play-song tokens --------------------------------------------------------
func can_play_song() -> bool:
	return play_tokens > 0

# Spend one play-song token. Returns true if one was available.
func spend_play_token() -> bool:
	if play_tokens <= 0:
		return false
	play_tokens -= 1
	return true

# Refill to full (the rewarded-ad reward). Idempotent; never exceeds MAX.
func refill_play_tokens() -> void:
	play_tokens = MAX_PLAY_TOKENS

# Credit the reward for the tile the player landed on, at the roll's multiplier
# (multiplier scales landing rewards, not distance — §3).
func grant_landing(multiplier: int = 1) -> Dictionary:
	var tile := current_tile()
	var gained_coins := BoardEconomy.coin_reward(tile.type, multiplier)
	var gained_dice := 0
	if tile.type == BoardModel.T_DICE:
		gained_dice = BoardEconomy.dice_tile_reward(multiplier)
	coins += gained_coins
	dice += gained_dice
	return {"tile": tile.type, "coins": gained_coins, "dice": gained_dice}

# Dice earned from a completed song — the primary progression source (§5).
func award_song_dice(grade: String, perfect_play: bool, full_combo: bool,
		first_completion: bool) -> Dictionary:
	var breakdown := BoardEconomy.dice_for_result(grade, perfect_play, full_combo, first_completion)
	dice += int(breakdown.total)
	return breakdown

func landmark_level(id: String) -> int:
	return int(landmark_levels.get(id, 0))

func can_upgrade(id: String) -> bool:
	var def := board.landmark_by_id(id) if board != null else null
	if def == null:
		return false
	var cost := BoardEconomy.landmark_upgrade_cost(def, landmark_level(id))
	return cost >= 0 and coins >= cost

# Spend coins to upgrade a landmark one stage. Returns {ok, level, cost, maxed}.
func upgrade_landmark(id: String) -> Dictionary:
	var def := board.landmark_by_id(id) if board != null else null
	if def == null:
		return {"ok": false}
	var lvl := landmark_level(id)
	var cost := BoardEconomy.landmark_upgrade_cost(def, lvl)
	if cost < 0 or coins < cost:
		return {"ok": false}
	coins -= cost
	landmark_levels[id] = lvl + 1
	return {"ok": true, "level": lvl + 1, "cost": cost, "maxed": (lvl + 1) >= def.max_level}

func completion_fraction() -> float:
	return BoardEconomy.completion_fraction(board, landmark_levels)

func is_complete() -> bool:
	return BoardEconomy.is_board_complete(board, landmark_levels, final_challenge_done)

# Mark the current board complete and record it (idempotent).
func mark_complete() -> void:
	var id := board.board_id if board != null else 0
	if id != 0 and not completed_board_ids.has(id):
		completed_board_ids.append(id)

func to_dict() -> Dictionary:
	return {
		"board_id": board.board_id if board != null else 0,
		"version": board.version if board != null else 1,
		"position": position, "dice": dice, "coins": coins,
		"landmark_levels": landmark_levels.duplicate(),
		"final_challenge_done": final_challenge_done,
		"completed": completed_board_ids.duplicate(),
		"roll_nonce": roll_nonce,
		"selected_skin": selected_skin,
		"unlocked_skins": unlocked_skins.duplicate(),
		"selected_dice": selected_dice,
		"unlocked_dice": unlocked_dice.duplicate(),
		"owned_cards": owned_cards.duplicate(),
		"card_plays": card_plays.duplicate(),
		"card_packs": card_packs,
		"play_tokens": play_tokens,
	}

static func from_dict(d: Dictionary, b: BoardModel.Board) -> BoardState:
	var s := BoardState.new(b)
	s.position = clampi(int(d.get("position", 0)), 0, maxi(0, b.tile_count - 1))
	s.dice = maxi(0, int(d.get("dice", 0)))
	s.coins = maxi(0, int(d.get("coins", 0)))
	var ll = d.get("landmark_levels", {})
	if ll is Dictionary:
		for k in ll:
			s.landmark_levels[String(k)] = int(ll[k])
	s.final_challenge_done = bool(d.get("final_challenge_done", false))
	var comp = d.get("completed", [])
	if comp is Array:
		s.completed_board_ids = comp.duplicate()
	s.roll_nonce = maxi(0, int(d.get("roll_nonce", 0)))
	s.selected_skin = String(d.get("selected_skin", "orb"))
	var skins = d.get("unlocked_skins", ["orb"])
	if skins is Array and not skins.is_empty():
		s.unlocked_skins = []
		for k in skins:
			s.unlocked_skins.append(String(k))
	if not s.unlocked_skins.has("orb"):
		s.unlocked_skins.append("orb")
	s.selected_dice = String(d.get("selected_dice", "standard"))
	var dts = d.get("unlocked_dice", ["standard"])
	if dts is Array and not dts.is_empty():
		s.unlocked_dice = []
		for k in dts:
			s.unlocked_dice.append(String(k))
	if not s.unlocked_dice.has("standard"):
		s.unlocked_dice.append("standard")
	var oc = d.get("owned_cards", [])
	if oc is Array:
		for k in oc:
			s.owned_cards.append(String(k))
	var cp = d.get("card_plays", {})
	if cp is Dictionary:
		for k in cp:
			s.card_plays[String(k)] = int(cp[k])
	s.card_packs = maxi(0, int(d.get("card_packs", 0)))
	# Old saves (pre play-tokens) default to a full tank.
	s.play_tokens = clampi(int(d.get("play_tokens", MAX_PLAY_TOKENS)), 0, MAX_PLAY_TOKENS)
	return s
