# CampaignDTO — Godot mirror of the Phase-6 artist-campaign read contracts
# (SPEC §11). snake_case, on-wire identical, so server JSON deserialises without
# remapping — exactly like the Phase-3 CatalogDTO and the Phase-5 ProgressionDTO.
#
# READ-ONLY by design. Campaigns are SERVER-AUTHORITATIVE: the server owns
# creation, the ordered tracklist, goals, featured placement, and — critically —
# AUTO-ACTIVATES / EXPIRES campaigns by SERVER time (SPEC §11). Nothing in this
# mirror grants, activates, expires or scores a campaign; it only shapes what the
# server returns so the in-game campaign page + home rows can render it.
#
# The one subtlety worth stating loudly: this client NEVER derives campaign
# state from the DEVICE clock. The authoritative `status` is the server string.
# The live countdown + any display status cross-check are computed strictly
# against a SERVER-supplied reference time (`server_time`), never
# `Time.get_unix_time_from_system()` — so a device with a wrong clock can never
# make an expired campaign look live or vice-versa.
#
# NOTE (rootLevelNeed): packages/contracts does not yet ship a campaign.ts /
# dto/campaigns.ts. These field names mirror the §11 SPEC + the 0001 data-model
# tables (campaigns / campaign_songs / campaign_goals). When the contracts owner
# lands the zod shapes, reconcile the field names here BYTE-FOR-BYTE (this file
# is the single Godot consumer of that shape — the same "mirrored contract" rule
# as CatalogDTO/ProgressionDTO, SPEC §17).
class_name CampaignDTO
extends RefCounted

# ---- Campaign status (mirror campaigns.status enum, migration 0001) --------
const STATUS_DRAFT := "draft"
const STATUS_SCHEDULED := "scheduled"
const STATUS_ACTIVE := "active"
const STATUS_EXPIRED := "expired"
const STATUSES := [STATUS_DRAFT, STATUS_SCHEDULED, STATUS_ACTIVE, STATUS_EXPIRED]

# ---- Goal kinds (mirror campaign_goals.kind enum, migration 0001) ----------
const GOAL_COMPLETE_ALL := "complete_all"
const GOAL_COMPLETE_EVERY_TRACK := "complete_every_track"
const GOAL_S_GRADE_ANY := "s_grade_any"
const GOAL_FULL_COMBO := "full_combo"
const GOAL_FINISH_ON_HARD := "finish_on_hard"
const GOAL_KINDS := [
	GOAL_COMPLETE_ALL, GOAL_COMPLETE_EVERY_TRACK, GOAL_S_GRADE_ANY,
	GOAL_FULL_COMBO, GOAL_FINISH_ON_HARD,
]

# Sentinel returned by time_remaining_ms when a campaign has no end bound (an
# open-ended campaign, or a draft without a window) — "no countdown to show".
const NO_TIME_REMAINING := -1


# ===========================================================================
# Pure time helpers (string → unix; NEVER read the device clock).
# ===========================================================================

# Parse an ISO-8601 timestamp to a unix second count. A pure string→int
# conversion (not a clock read): tolerates a trailing "Z", a fractional-second
# part, and a numeric "+hh:mm"/"-hh:mm" offset by normalising to the naive
# "YYYY-MM-DDTHH:MM:SS" form Godot's parser accepts. "" / invalid → 0.
static func iso_to_unix(iso: String) -> int:
	var t := iso.strip_edges()
	if t == "":
		return 0
	# Drop a fractional-second part (".123").
	var dot := t.find(".")
	if dot != -1:
		t = t.substr(0, dot)
	# Drop a trailing "Z".
	if t.ends_with("Z") or t.ends_with("z"):
		t = t.substr(0, t.length() - 1)
	# Drop a numeric timezone offset that appears AFTER the date (index > 10) so
	# the leading date's own dashes are never touched.
	for sign_char in ["+", "-"]:
		var off := t.find(sign_char, 11)
		if off != -1:
			t = t.substr(0, off)
	t = t.strip_edges()
	# Reject anything that is not a real "YYYY-MM-DD[...]" date so the engine
	# parser is never handed garbage (which it logs an error for).
	if not _looks_like_date(t):
		return 0
	return int(Time.get_unix_time_from_datetime_string(t))

# True when `t` begins with a numeric "YYYY-MM-DD" date prefix.
static func _looks_like_date(t: String) -> bool:
	if t.length() < 10:
		return false
	if t[4] != "-" or t[7] != "-":
		return false
	for idx in [0, 1, 2, 3, 5, 6, 8, 9]:
		if not (t[idx] >= "0" and t[idx] <= "9"):
			return false
	return true


# ===========================================================================
# Reusable light refs (reuse CatalogDTO where the shapes already exist, so the
# tracklist never drifts from the catalog card contract — SPEC §17).
# ===========================================================================

# A campaign goal (SPEC §11). Rewards are cosmetic / noncompetitive only.
class Goal:
	var id: String = ""
	var kind: String = CampaignDTO.GOAL_COMPLETE_ALL
	var title: String = ""         # server display text ("" when absent)
	var description: String = ""   # server display text ("" when absent)
	var params: Dictionary = {}
	var reward_badge: String = ""  # "" when null (cosmetic — SPEC §11)

	static func from_dict(d: Dictionary) -> Goal:
		var g := Goal.new()
		g.id = DtoUtil.s(d, "id")
		g.kind = DtoUtil.s(d, "kind", CampaignDTO.GOAL_COMPLETE_ALL)
		g.title = DtoUtil.s(d, "title")
		g.description = DtoUtil.s(d, "description")
		g.params = DtoUtil.obj(d, "params")
		g.reward_badge = DtoUtil.sn(d, "reward_badge")
		return g


# One tracklist entry (a campaign_songs row joined to its catalog card). Reuses
# CatalogDTO.Song for the card fields, and carries the campaign-specific extras:
# ordered `position`, the `free_unlock` window flag, and the PER-SONG visualizer
# override that (when present) wins over the campaign default (SPEC §7/§11).
class Track:
	var position: int = 0
	var free_unlock: bool = false
	var song: CatalogDTO.Song = null
	# {mode, intensity, palette:{primary,secondary,accent,background}} — empty when
	# the track inherits the campaign default (and ultimately the song/brand default).
	var visualizer_override: Dictionary = {}

	static func from_dict(d: Dictionary) -> Track:
		var t := Track.new()
		t.position = maxi(0, DtoUtil.i(d, "position"))
		t.free_unlock = DtoUtil.b(d, "free_unlock")
		# The card fields may be nested under "song" (join shape) or inline.
		var song_dict := DtoUtil.obj(d, "song")
		if song_dict.is_empty():
			song_dict = d
		t.song = CatalogDTO.Song.from_dict(song_dict)
		t.visualizer_override = DtoUtil.obj(d, "visualizer_override")
		return t

	func song_id() -> String:
		return song.song_id if song != null else ""


# A campaign CARD — enough for the home rows (featured / free-unlock) and the
# list. The detail (Campaign) adds description + tracklist + goals.
class Summary:
	var id: String = ""
	var artist: CatalogDTO.ArtistRef = null
	var title: String = ""
	var cover_url: String = ""
	var status: String = CampaignDTO.STATUS_DRAFT   # SERVER-authoritative
	var featured: bool = false                       # admin-curated (SPEC §11)
	var starts_at: String = ""                       # "" when open-start
	var ends_at: String = ""                         # "" when open-ended
	var track_count: int = 0
	var free_unlock_count: int = 0
	# Campaign-default visualizer ({mode, intensity, palette}) — the baseline a
	# track inherits when it has no per-song override. Empty → brand default.
	var visualizer: Dictionary = {}
	# SERVER reference time this payload was produced at — the ONLY clock used for
	# countdown/status derivation. Assigned from the response envelope's
	# `server_time` by CampaignService; never the device clock.
	var server_time: String = ""

	static func from_dict(d: Dictionary) -> Summary:
		var c := Summary.new()
		c.id = DtoUtil.s(d, "id")
		c.artist = CatalogDTO.ArtistRef.from_dict(DtoUtil.obj(d, "artist"))
		c.title = DtoUtil.s(d, "title")
		c.cover_url = DtoUtil.sn(d, "cover_url")
		c.status = DtoUtil.s(d, "status", CampaignDTO.STATUS_DRAFT)
		c.featured = DtoUtil.b(d, "featured")
		c.starts_at = DtoUtil.sn(d, "starts_at")
		c.ends_at = DtoUtil.sn(d, "ends_at")
		c.track_count = maxi(0, DtoUtil.i(d, "track_count"))
		c.free_unlock_count = maxi(0, DtoUtil.i(d, "free_unlock_count"))
		c.visualizer = DtoUtil.obj(d, "visualizer")
		c.server_time = DtoUtil.sn(d, "server_time")
		return c

	# ---- status / time-remaining derivation (server-time only) ------------

	func starts_unix() -> int:
		return CampaignDTO.iso_to_unix(starts_at)

	func ends_unix() -> int:
		return CampaignDTO.iso_to_unix(ends_at)

	func server_now_unix() -> int:
		return CampaignDTO.iso_to_unix(server_time)

	func has_window() -> bool:
		return ends_unix() > 0

	# The SERVER's authoritative display status — the client never overrides it.
	func status_label() -> String:
		return status if CampaignDTO.STATUSES.has(status) else CampaignDTO.STATUS_DRAFT

	func is_active() -> bool:
		return status_label() == CampaignDTO.STATUS_ACTIVE

	# Expired campaigns remain READ-ONLY history where appropriate (SPEC §11).
	func is_read_only() -> bool:
		return status_label() == CampaignDTO.STATUS_EXPIRED

	# Milliseconds until `ends_at`, measured from a SERVER reference second count
	# (pass server_now_unix(), or a server time from another read). Clamped at 0.
	# NO_TIME_REMAINING (-1) when the campaign is open-ended (no end bound).
	func time_remaining_ms(server_now: int) -> int:
		var ends := ends_unix()
		if ends <= 0:
			return CampaignDTO.NO_TIME_REMAINING
		return maxi(0, (ends - server_now) * 1000)

	# Live countdown using this payload's own server_time (no device clock).
	func time_remaining_ms_now() -> int:
		return time_remaining_ms(server_now_unix())

	# Recompute the DISPLAY status from the SERVER reference time, mirroring the
	# server's auto-activate/expire rule (SPEC §11) for a live countdown label.
	# The server `status` is authoritative; this only ever consumes a SERVER time.
	# `draft` is a manual state and is never time-derived.
	func derive_status(server_now: int) -> String:
		if status_label() == CampaignDTO.STATUS_DRAFT:
			return CampaignDTO.STATUS_DRAFT
		var starts := starts_unix()
		var ends := ends_unix()
		if starts > 0 and server_now < starts:
			return CampaignDTO.STATUS_SCHEDULED
		if ends > 0 and server_now >= ends:
			return CampaignDTO.STATUS_EXPIRED
		return CampaignDTO.STATUS_ACTIVE

	func live_status() -> String:
		return derive_status(server_now_unix())


# Full campaign detail (GET /campaigns/:id) — the in-game campaign page payload
# (SPEC §11): artwork/artist/description/tracklist/time-remaining/goals/leaderboard.
class Campaign:
	extends Summary
	var description: String = ""
	var tracklist: Array = []       # Array[Track], ordered by position
	var goals: Array = []           # Array[Goal]
	# Artist profile links (Listen/Follow — SPEC §11/§13; pasted PUBLIC URLs only).
	var external_links: Array = []  # Array[Dictionary] (ExternalLink; untrusted)

	static func from_detail(d: Dictionary) -> Campaign:
		var c := Campaign.new()
		# Reuse the Summary fields.
		var base := Summary.from_dict(d)
		c.id = base.id
		c.artist = base.artist
		c.title = base.title
		c.cover_url = base.cover_url
		c.status = base.status
		c.featured = base.featured
		c.starts_at = base.starts_at
		c.ends_at = base.ends_at
		c.track_count = base.track_count
		c.free_unlock_count = base.free_unlock_count
		c.visualizer = base.visualizer
		c.server_time = base.server_time
		# Detail-only fields.
		c.description = DtoUtil.sn(d, "description")
		c.tracklist.clear()
		for row in DtoUtil.arr(d, "tracklist"):
			if row is Dictionary:
				c.tracklist.append(Track.from_dict(row))
		c.tracklist.sort_custom(func(a, b): return a.position < b.position)
		# Keep track_count honest when the server omitted it.
		if c.track_count == 0:
			c.track_count = c.tracklist.size()
		c.goals.clear()
		for row in DtoUtil.arr(d, "goals"):
			if row is Dictionary:
				c.goals.append(Goal.from_dict(row))
		c.external_links = DtoUtil.arr(d, "external_links")
		return c

	# The ordered track at `index`, or null.
	func track_at(index: int) -> Track:
		if index < 0 or index >= tracklist.size():
			return null
		return tracklist[index]

	func track_for_song(song_id: String) -> Track:
		for t in tracklist:
			if t.song_id() == song_id:
				return t
		return null


# GET /campaigns?status=active response (and the home-rows source). Carries the
# single SERVER reference time that every card's countdown is measured against.
class ListResponse:
	var server_time: String = ""
	var campaigns: Array = []   # Array[Summary]

	static func from_dict(d: Dictionary) -> ListResponse:
		var r := ListResponse.new()
		r.server_time = DtoUtil.sn(d, "server_time")
		r.campaigns.clear()
		for row in DtoUtil.arr(d, "campaigns"):
			if row is Dictionary:
				var s := Summary.from_dict(row)
				# Stamp the server reference onto each card so its countdown/status
				# derivation uses the server clock, not the device clock.
				if s.server_time == "":
					s.server_time = r.server_time
				r.campaigns.append(s)
		return r

	# The admin-curated featured campaigns, newest-window first (SPEC §8/§11).
	func featured() -> Array:
		var out: Array = []
		for c in campaigns:
			if c.featured:
				out.append(c)
		return out

	# Campaigns offering a free-unlock window (home "free-unlock campaigns" row).
	func free_unlock() -> Array:
		var out: Array = []
		for c in campaigns:
			if c.free_unlock_count > 0:
				out.append(c)
		return out


# ===========================================================================
# Per-song visualizer override resolution (SPEC §7/§11).
#
# Resolution order, highest priority first:
#   1. the TRACK's per-song visualizer_override,
#   2. the CAMPAIGN default visualizer,
#   3. {} → the gameplay scene falls back to the song's own config and ultimately
#      the brand default (bars + brand palette) via VisualizerRuntimeConfig.from_song.
#
# The returned dict is the SAME {mode, intensity, palette} shape the gameplay
# scene already feeds VisualizerHost through GameFlow.pending_visualizer (Phase 5).
# A duplicate is returned so a caller can never mutate the parsed payload.
# ===========================================================================
static func resolve_visualizer(campaign: Summary, track: Track) -> Dictionary:
	if track != null and not track.visualizer_override.is_empty():
		return track.visualizer_override.duplicate(true)
	if campaign != null and not campaign.visualizer.is_empty():
		return campaign.visualizer.duplicate(true)
	return {}
