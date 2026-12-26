# TourModels — typed, parsed mirrors of the World Tour server payloads
# (migration 0011 / services/api/src/modules/tour). Pure parsing from the
# Dictionary an ApiResult carries; defensive against missing fields.
class_name TourModels
extends RefCounted

class Energy extends RefCounted:
	var encores: int = 0
	var cap: int = 30
	var regen_seconds: int = 360
	var next_at: String = ""
	var full_at: String = ""
	static func parse(d: Dictionary) -> Energy:
		var e := Energy.new()
		e.encores = DtoUtil.i(d, "encores", 0)
		e.cap = maxi(1, DtoUtil.i(d, "cap", 30))
		e.regen_seconds = maxi(1, DtoUtil.i(d, "regen_seconds", 360))
		e.next_at = DtoUtil.s(d, "next_at", "")
		e.full_at = DtoUtil.s(d, "full_at", "")
		return e
	func is_full() -> bool:
		return encores >= cap

class Tile extends RefCounted:
	var type: String = "unknown"
	var raw: Dictionary = {}
	static func parse(d: Dictionary) -> Tile:
		var t := Tile.new()
		t.type = DtoUtil.s(d, "type", "unknown")
		t.raw = d.duplicate(true)
		return t

class Board extends RefCounted:
	var city_id: String = ""
	var position: int = 0
	var rep: int = 0
	var milestones_claimed: int = 0
	var headliner_cleared: bool = false
	var cities_cleared: int = 0
	var rng_seed: int = 0
	static func parse(d: Dictionary) -> Board:
		var b := Board.new()
		b.city_id = DtoUtil.s(d, "city_id", "")
		b.position = DtoUtil.i(d, "position", 0)
		b.rep = DtoUtil.i(d, "rep", 0)
		b.milestones_claimed = DtoUtil.i(d, "milestones_claimed", 0)
		b.headliner_cleared = DtoUtil.b(d, "headliner_cleared", false)
		b.cities_cleared = DtoUtil.i(d, "cities_cleared", 0)
		b.rng_seed = DtoUtil.i(d, "rng_seed", 0)
		return b

class City extends RefCounted:
	var id: String = ""
	var name: String = ""
	var tier: int = 1
	var milestone_target: int = 100
	var theme: Dictionary = {}
	var tiles: Array = []          # Array[Tile]
	var reward_table: Dictionary = {}
	static func parse(d: Dictionary) -> City:
		var c := City.new()
		c.id = DtoUtil.s(d, "id", "")
		c.name = DtoUtil.s(d, "name", "")
		c.tier = maxi(1, DtoUtil.i(d, "tier", 1))
		c.milestone_target = maxi(1, DtoUtil.i(d, "milestone_target", 100))
		c.theme = DtoUtil.obj(d, "theme")
		c.reward_table = DtoUtil.obj(d, "reward_table")
		c.tiles = []
		for raw in DtoUtil.arr(d, "tiles"):
			if raw is Dictionary:
				c.tiles.append(Tile.parse(raw))
		return c
	func tile_count() -> int:
		return tiles.size()
	func tile_at(i: int) -> Tile:
		if i >= 0 and i < tiles.size():
			return tiles[i]
		return Tile.new()

class Chest extends RefCounted:
	var id: String = ""
	var tier: String = "common"
	var city_id: String = ""
	var source: String = ""
	static func parse(d: Dictionary) -> Chest:
		var ch := Chest.new()
		ch.id = DtoUtil.s(d, "id", "")
		ch.tier = DtoUtil.s(d, "tier", "common")
		ch.city_id = DtoUtil.s(d, "city_id", "")
		ch.source = DtoUtil.s(d, "source", "")
		return ch

class Challenge extends RefCounted:
	var id: String = ""
	var owner_id: String = ""
	var song_id: String = ""
	var difficulty: String = "medium"
	var city_id: String = ""
	var score: int = 0
	var grade: String = "D"
	static func parse(d: Dictionary) -> Challenge:
		var c := Challenge.new()
		c.id = DtoUtil.s(d, "id", "")
		c.owner_id = DtoUtil.s(d, "owner_id", "")
		c.song_id = DtoUtil.s(d, "song_id", "")
		c.difficulty = DtoUtil.s(d, "difficulty", "medium")
		c.city_id = DtoUtil.s(d, "city_id", "")
		c.score = DtoUtil.i(d, "score", 0)
		c.grade = DtoUtil.s(d, "grade", "D")
		return c

class CoopEvent extends RefCounted:
	var id: String = ""
	var name: String = ""
	var target: int = 1
	var progress: int = 0
	static func parse(d: Dictionary) -> CoopEvent:
		var e := CoopEvent.new()
		e.id = DtoUtil.s(d, "id", "")
		e.name = DtoUtil.s(d, "name", "")
		e.target = maxi(1, DtoUtil.i(d, "target", 1))
		e.progress = maxi(0, DtoUtil.i(d, "progress", 0))
		return e
	func percent() -> float:
		return clampf(float(progress) / float(target), 0.0, 1.0)

# The parsed /tour/sync payload: energy + (maybe) board + unopened chests.
class Sync extends RefCounted:
	var energy: Energy = Energy.new()
	var board: Board = null
	var chests: Array = []  # Array[Chest]
	static func parse(d: Dictionary) -> Sync:
		var s := Sync.new()
		s.energy = Energy.parse(DtoUtil.obj(d, "energy"))
		var board_raw = d.get("board", null)
		s.board = Board.parse(board_raw) if board_raw is Dictionary else null
		s.chests = []
		for raw in DtoUtil.arr(d, "chests"):
			if raw is Dictionary:
				s.chests.append(Chest.parse(raw))
		return s
