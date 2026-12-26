# CatalogDTO — Godot mirror of the Phase-3 catalog contracts (SPEC §8), mirroring
# packages/contracts/src/dto/catalog.ts byte-for-byte in field names (snake_case,
# on-wire identical) so server JSON deserialises without remapping (like the
# Phase-2 Chart mirror).
#
# Grouped under one class_name with inner classes (CatalogDTO.Song,
# CatalogDTO.SongDetail, …) to keep the global namespace small; each inner class
# exposes a static `from_dict`. Nothing is redefined — these are read-only views
# of what the server returns. Popularity is the server's bounded, non-gameable
# indicator (SPEC §8); the client only displays it.
class_name CatalogDTO
extends RefCounted

# --- enum-mirror string constants (mirror catalog.ts) ----------------------
const SORT_TRENDING := "trending"
const SORT_NEWEST := "newest"
const SORT_MOST_PLAYED := "most_played"
const SORT_POPULARITY := "popularity"
const SORT_TITLE := "title"
const SORT_ARTIST := "artist"
const SORTS := [SORT_TRENDING, SORT_NEWEST, SORT_MOST_PLAYED, SORT_POPULARITY, SORT_TITLE, SORT_ARTIST]

# PopularityTier
const TIER_NEW := "new"
const TIER_RISING := "rising"
const TIER_POPULAR := "popular"
const TIER_HOT := "hot"

# UnlockSource (mirror entitlements.ts UnlockSource)
const UNLOCK_SOURCE_TOKEN := "token"
const UNLOCK_SOURCE_FREE_CAMPAIGN := "free_campaign"
const UNLOCK_SOURCE_GRANT := "grant"


# Minimal public reference to the artist behind a song.
class ArtistRef:
	var artist_id: String = ""
	var display_name: String = ""

	static func from_dict(d: Dictionary) -> ArtistRef:
		var r := ArtistRef.new()
		r.artist_id = DtoUtil.s(d, "artist_id")
		r.display_name = DtoUtil.s(d, "display_name")
		return r


# Bounded, non-gameable popularity indicator (SPEC §8).
class Popularity:
	var tier: String = CatalogDTO.TIER_NEW
	var score: int = 0           # 0..100 composite
	var unique_players: int = 0  # privacy-safe count

	static func from_dict(d: Dictionary) -> Popularity:
		var p := Popularity.new()
		p.tier = DtoUtil.s(d, "tier", CatalogDTO.TIER_NEW)
		p.score = clampi(DtoUtil.i(d, "score"), 0, 100)
		p.unique_players = maxi(0, DtoUtil.i(d, "unique_players"))
		return p


# The caller's unlock status for a song (SPEC §8/§10). `unlocked` is false for
# anonymous callers. `free_to_unlock` is true inside an active free-unlock window.
class UnlockStatus:
	var unlocked: bool = false
	var source: String = ""  # UnlockSource or "" when not unlocked
	var free_to_unlock: bool = false

	static func from_dict(d: Dictionary) -> UnlockStatus:
		var u := UnlockStatus.new()
		u.unlocked = DtoUtil.b(d, "unlocked")
		u.source = DtoUtil.sn(d, "source")
		u.free_to_unlock = DtoUtil.b(d, "free_to_unlock")
		return u


# A difficulty that is actually available (published chart) for a song — used to
# bind the exact immutable chart version for gameplay (SPEC §6/§16).
class DifficultyInfo:
	var difficulty: String = Difficulty.EASY
	var chart_id: String = ""
	var chart_version: int = 1
	var note_count: int = 0
	var max_score: int = 0
	var content_hash: String = ""

	static func from_dict(d: Dictionary) -> DifficultyInfo:
		var c := DifficultyInfo.new()
		c.difficulty = DtoUtil.s(d, "difficulty", Difficulty.EASY)
		c.chart_id = DtoUtil.s(d, "chart_id")
		c.chart_version = maxi(1, DtoUtil.i(d, "chart_version", 1))
		c.note_count = maxi(0, DtoUtil.i(d, "note_count"))
		c.max_score = maxi(0, DtoUtil.i(d, "max_score"))
		c.content_hash = DtoUtil.s(d, "content_hash")
		return c


# A catalog card (SPEC §8 "song cards").
class Song:
	var song_id: String = ""
	var title: String = ""
	var artist: ArtistRef = null
	var genre: String = ""            # nullable → "" when absent
	var duration_ms: int = 0          # nullable → 0 when absent
	var has_duration: bool = false
	var cover_url: String = ""
	var preview_url: String = ""
	var difficulties: Array[String] = []   # ascending easy→hard
	var popularity: Popularity = null
	var unlock: UnlockStatus = null
	var visualizer_mode: String = "bars"
	var published_at: String = ""

	static func from_dict(d: Dictionary) -> Song:
		var s := Song.new()
		s.song_id = DtoUtil.s(d, "song_id")
		s.title = DtoUtil.s(d, "title")
		s.artist = ArtistRef.from_dict(DtoUtil.obj(d, "artist"))
		s.genre = DtoUtil.sn(d, "genre")
		s.has_duration = DtoUtil.has_value(d, "duration_ms")
		s.duration_ms = maxi(0, DtoUtil.i(d, "duration_ms"))
		s.cover_url = DtoUtil.sn(d, "cover_url")
		s.preview_url = DtoUtil.sn(d, "preview_url")
		s.difficulties.clear()
		for v in DtoUtil.arr(d, "difficulties"):
			s.difficulties.append(str(v))
		s.popularity = Popularity.from_dict(DtoUtil.obj(d, "popularity"))
		s.unlock = UnlockStatus.from_dict(DtoUtil.obj(d, "unlock"))
		s.visualizer_mode = DtoUtil.s(d, "visualizer_mode", "bars")
		s.published_at = DtoUtil.sn(d, "published_at")
		return s

	# Convenience for cards: is this song playable without spending a token?
	func is_unlocked() -> bool:
		return unlock != null and unlock.unlocked


# Full public detail for one published song (GET /catalog/:id).
class SongDetail:
	extends Song
	var charts: Array = []            # Array[DifficultyInfo]
	var visualizer: Dictionary = {}   # VisualizerConfig (mode/palette/intensity)
	var external_links: Array = []    # Array[Dictionary] (ExternalLink)
	var content_hash: String = ""

	static func from_detail(d: Dictionary) -> SongDetail:
		var sd := SongDetail.new()
		# Reuse the Song fields.
		var base := Song.from_dict(d)
		sd.song_id = base.song_id
		sd.title = base.title
		sd.artist = base.artist
		sd.genre = base.genre
		sd.has_duration = base.has_duration
		sd.duration_ms = base.duration_ms
		sd.cover_url = base.cover_url
		sd.preview_url = base.preview_url
		sd.difficulties = base.difficulties
		sd.popularity = base.popularity
		sd.unlock = base.unlock
		sd.visualizer_mode = base.visualizer_mode
		sd.published_at = base.published_at
		# Detail-only fields.
		sd.charts.clear()
		for cd in DtoUtil.arr(d, "charts"):
			if cd is Dictionary:
				sd.charts.append(DifficultyInfo.from_dict(cd))
		sd.visualizer = DtoUtil.obj(d, "visualizer")
		sd.external_links = DtoUtil.arr(d, "external_links")
		sd.content_hash = DtoUtil.sn(d, "content_hash")
		return sd

	# The published chart for a difficulty, or null.
	func chart_for(difficulty: String) -> DifficultyInfo:
		for c in charts:
			if c.difficulty == difficulty:
				return c
		return null


# GET /catalog/:id/preview — a short streamable preview reference (SPEC §8/§13).
# Audio is always the artist's uploaded-master-derived preview.
class SongPreview:
	var song_id: String = ""
	var preview_url: String = ""
	var content_type: String = "audio/mpeg"
	var duration_ms: int = 0
	var has_duration: bool = false
	var expires_at: String = ""  # "" for a public CDN URL

	static func from_dict(d: Dictionary) -> SongPreview:
		var p := SongPreview.new()
		p.song_id = DtoUtil.s(d, "song_id")
		p.preview_url = DtoUtil.s(d, "preview_url")
		p.content_type = DtoUtil.s(d, "content_type", "audio/mpeg")
		p.has_duration = DtoUtil.has_value(d, "duration_ms")
		p.duration_ms = maxi(0, DtoUtil.i(d, "duration_ms"))
		p.expires_at = DtoUtil.sn(d, "expires_at")
		return p


# GET /catalog — one page of cards + an opaque cursor (SPEC §20 pagination).
class ListPage:
	var items: Array = []        # Array[Song]
	var next_cursor: String = "" # "" at the end (contract: nextCursor null)
	var has_more: bool = false

	static func from_dict(d: Dictionary) -> ListPage:
		var page := ListPage.new()
		page.items.clear()
		for it in DtoUtil.arr(d, "items"):
			if it is Dictionary:
				page.items.append(Song.from_dict(it))
		page.has_more = DtoUtil.has_value(d, "nextCursor")
		page.next_cursor = DtoUtil.sn(d, "nextCursor")
		return page
