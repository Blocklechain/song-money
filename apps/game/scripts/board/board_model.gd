# BoardModel — the data-driven board definition + a deterministic generator for
# the 1,000-board progression (World Board spec §5/§8/§19). Pure, tree-free and
# network-free, so the whole board layer is unit-testable headlessly.
#
# A Board is a ring of TileDefs (each with a type + optional landmark binding) and
# a set of LandmarkDefs (5 upgrade stages each). Layouts are generated from a seed
# so they are STABLE across sessions/devices and versioned — the same (seed,
# version) always yields byte-identical tiles. Hand-authored and artist-sponsored
# boards use the same shape.
class_name BoardModel
extends RefCounted

# --- Tile type ids (data-driven strings; §6) -------------------------------
const T_START := "start"
const T_COINS_S := "coins_small"
const T_COINS_M := "coins_medium"
const T_COINS_L := "coins_large"
const T_JACKPOT := "jackpot"
const T_DICE := "dice"
const T_MUSIC := "music_note"
const T_ARTIST := "artist"
const T_MYSTERY := "mystery"
const T_REMIX := "remix"
const T_TREASURE := "treasure"
const T_LANDMARK := "landmark"
const T_EVENT := "event"
const T_BONUS := "bonus"
const T_SHIELD := "shield"
const T_REST := "rest"
# Emblade's Challenge — landing here launches a full rhythm CHALLENGE level that
# plays one of Emblade's own tracks (see EmbladeSongs). Placed explicitly like
# events (never from the weighted pool) so a board always has exactly N of them.
const T_CHALLENGE := "challenge"

# One movement space on the board.
class TileDef extends RefCounted:
	var index: int = 0
	var type: String = "rest"
	var landmark_id: String = ""   # set only when type == T_LANDMARK
	var event_kind: int = 0        # 1..3 when type == T_EVENT (picks the mini-game), else 0

	func _init(i: int = 0, t: String = "rest", lm: String = "", ek: int = 0) -> void:
		index = i
		type = t
		landmark_id = lm
		event_kind = ek

	func to_dict() -> Dictionary:
		return {"index": index, "type": type, "landmark_id": landmark_id, "event_kind": event_kind}

# An upgradeable landmark (5 stages; §7). Upgrade cost grows geometrically within
# the board so later stages cost more without a hand-tuned table per board.
class LandmarkDef extends RefCounted:
	var id: String = ""
	var name: String = ""
	var max_level: int = 5
	var base_cost: int = 100
	var growth: float = 1.6

	func _init(id_: String = "", name_: String = "", max_: int = 5,
			base: int = 100, g: float = 1.6) -> void:
		id = id_
		name = name_
		max_level = max_
		base_cost = base
		growth = g

	# Coin cost to go from `level` → `level + 1` (level in 0..max_level-1).
	func upgrade_cost(level: int) -> int:
		return int(round(base_cost * pow(growth, level)))

# A complete board definition.
class Board extends RefCounted:
	var board_id: int = 0
	var name: String = ""
	var chapter_id: int = 0
	var theme: String = ""
	# Musical genre of the songs that play on this board — drives the board's
	# visual theme (palette, waveform, motion). Set by the catalog assignment;
	# defaults to "melodic" for the hand-authored starter board.
	var genre: String = "melodic"
	var palette: Dictionary = {}          # {bg, accent, secondary} hex strings
	var generation_seed: int = 0
	var version: int = 1
	var tile_count: int = 0
	var path_type: String = "rounded_loop"
	var difficulty: String = "beginner"
	var tiles: Array = []                  # Array[TileDef]
	var landmarks: Array = []              # Array[LandmarkDef]
	var reward_dice: int = 0
	var reward_coins: int = 0
	var next_board_id: int = 0

	func landmark_by_id(id: String) -> LandmarkDef:
		for lm in landmarks:
			if (lm as LandmarkDef).id == id:
				return lm
		return null

	func tile_at(i: int) -> TileDef:
		if tiles.is_empty():
			return TileDef.new()
		return tiles[clampi(i, 0, tiles.size() - 1)]

# --- Deterministic generation ----------------------------------------------
# Lay out `tile_count` tiles: START at index 0, the landmarks spread evenly
# around the ring as T_LANDMARK tiles, and every remaining tile drawn from the
# weighted distribution with the board's seed. Pure function of (seed, version,
# inputs) → identical layout every time.
static func generate(board_id: int, chapter_id: int, name: String, theme: String,
		palette: Dictionary, seed: int, tile_count: int, path_type: String,
		landmarks: Array, tile_weights: Dictionary, difficulty: String = "beginner",
		reward_dice: int = 15, reward_coins: int = 1000, next_board_id: int = 0,
		version: int = 1, event_count: int = 3, challenge_count: int = 2) -> Board:
	var b := Board.new()
	b.board_id = board_id
	b.chapter_id = chapter_id
	b.name = name
	b.theme = theme
	b.palette = palette.duplicate()
	b.generation_seed = seed
	b.version = version
	b.tile_count = maxi(4, tile_count)
	b.path_type = path_type
	b.difficulty = difficulty
	b.landmarks = landmarks
	b.reward_dice = reward_dice
	b.reward_coins = reward_coins
	b.next_board_id = next_board_id if next_board_id != 0 else board_id + 1

	# Place landmark tiles at evenly spaced slots (never index 0 = START).
	var lm_slots := {}
	var n := landmarks.size()
	for j in range(n):
		var idx := int(round(float(j + 1) * b.tile_count / float(n + 1)))
		idx = clampi(idx, 1, b.tile_count - 1)
		while lm_slots.has(idx):
			idx = (idx % (b.tile_count - 1)) + 1
		lm_slots[idx] = (landmarks[j] as LandmarkDef).id

	# Place EXACTLY `event_count` event tiles, spread around the ring (avoiding
	# START + landmark slots), each tagged with a distinct mini-game kind cycling
	# 1→2→3. Events never come from the random weighted pool (stripped below), so a
	# board always has precisely these event spaces.
	var event_slots := {}
	var ek := 1
	for e in range(event_count):
		var eidx := int(round(float(e + 1) * b.tile_count / float(event_count + 1)))
		eidx = clampi(eidx, 1, b.tile_count - 1)
		var guard := 0
		while (eidx == 0 or lm_slots.has(eidx) or event_slots.has(eidx)) and guard < b.tile_count * 2:
			eidx = (eidx % (b.tile_count - 1)) + 1
			guard += 1
		if eidx != 0 and not lm_slots.has(eidx) and not event_slots.has(eidx):
			event_slots[eidx] = ek
			ek = (ek % 3) + 1

	# Place EXACTLY `challenge_count` Emblade's Challenge tiles, spread around the
	# ring and offset half a spacing from the events so the two never cluster. Like
	# events, they are explicit (never from the weighted pool), so every board has a
	# fixed number of challenge squares regardless of seed.
	var challenge_slots := {}
	for c in range(challenge_count):
		var cidx := int(round((float(c) + 0.5) * b.tile_count / float(maxi(1, challenge_count))))
		cidx = clampi(cidx, 1, b.tile_count - 1)
		var cguard := 0
		while (cidx == 0 or lm_slots.has(cidx) or event_slots.has(cidx) or challenge_slots.has(cidx)) and cguard < b.tile_count * 2:
			cidx = (cidx % (b.tile_count - 1)) + 1
			cguard += 1
		if cidx != 0 and not lm_slots.has(cidx) and not event_slots.has(cidx) and not challenge_slots.has(cidx):
			challenge_slots[cidx] = true

	# The weighted pool never produces events or challenges (placed explicitly above).
	var weights := tile_weights.duplicate()
	weights.erase(T_EVENT)
	weights.erase(T_CHALLENGE)

	var st := TourRoll.seed_state(seed & TourRoll.MASK)
	var tiles: Array = []
	for i in range(b.tile_count):
		if i == 0:
			tiles.append(TileDef.new(0, T_START))
		elif lm_slots.has(i):
			tiles.append(TileDef.new(i, T_LANDMARK, String(lm_slots[i])))
		elif event_slots.has(i):
			tiles.append(TileDef.new(i, T_EVENT, "", int(event_slots[i])))
		elif challenge_slots.has(i):
			tiles.append(TileDef.new(i, T_CHALLENGE))
		else:
			tiles.append(TileDef.new(i, _weighted_pick(st, weights)))
	b.tiles = tiles
	return b

# Deterministic weighted pick advancing the shared PRNG state. Keys iterated in
# sorted order so the pick is stable regardless of Dictionary insertion order.
static func _weighted_pick(st: Array, weights: Dictionary) -> String:
	var keys := weights.keys()
	keys.sort()
	var total := 0.0
	for k in keys:
		total += float(weights[k])
	if total <= 0.0:
		return T_REST
	var r := TourRoll.next_(st) * total
	for k in keys:
		r -= float(weights[k])
		if r < 0.0:
			return String(k)
	return String(keys[keys.size() - 1])

# --- Hand-authored flagship: Board 1, "Melody Meadow" (§7/§15/§19) ----------
static func melody_meadow() -> Board:
	var landmarks: Array = [
		LandmarkDef.new("starter_stage", "Starter Stage", 5, 80, 1.5),
		LandmarkDef.new("vinyl_fountain", "Vinyl Fountain", 5, 120, 1.5),
		LandmarkDef.new("melody_cafe", "Melody Café", 5, 160, 1.5),
		LandmarkDef.new("music_garden", "Music Garden", 5, 200, 1.5),
		LandmarkDef.new("sound_tower", "Sound Tower", 5, 260, 1.5),
	]
	# Warm, playful meadow palette (deep green + golden + sky) — never near-black.
	var palette := {"bg": "#173a2b", "accent": "#ffd166", "secondary": "#4cc9f0"}
	var weights := {
		T_COINS_S: 20, T_COINS_M: 10, T_COINS_L: 5, T_DICE: 15, T_MUSIC: 15,
		T_MYSTERY: 10, T_ARTIST: 10, T_REMIX: 5, T_EVENT: 5, T_BONUS: 5,
	}
	return generate(1, 1, "Melody Meadow", "musical_meadow", palette, 1001, 28,
		"rounded_loop", landmarks, weights, "beginner", 15, 1000, 2, 1)
