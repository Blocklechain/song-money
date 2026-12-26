# CampaignNav — the Phase-6 navigation + handoff seam for the in-game campaign
# page (SPEC §11), kept ENTIRELY out of the lead-owned GameFlow file.
#
# GameFlow owns the nav enum (`State`), the `_VIEWS` registry and the `pending_*`
# handoff vars (Phase 2–5). Adding a CAMPAIGN screen the "proper" way means
# editing that file (a new enum value + a `pending_campaign_id` var + a `_VIEWS`
# entry). This seam avoids fighting the lead-owned file by using the two ADDITIVE
# hooks GameFlow already exposes:
#
#   * `GameFlow.register_view(state_int, scene)` — the documented runtime path for
#     a build agent to add a screen WITHOUT editing `_VIEWS`; and
#   * a `pending_*` handoff — which we carry on a GameFlow metadata slot until the
#     lead adds the real `pending_campaign_id` var (we transparently prefer the
#     real var the moment it exists).
#
# So the campaign page is fully navigable at runtime today, and the lead's
# integration pass just swaps these shims for the real enum/var. The EXACT diff
# the lead should apply is documented as a rootLevelNeed in docs/CAMPAIGNS_CLIENT.md.
#
# This also owns the campaign → gameplay handoff, including the per-song
# visualizer override resolution that flows into the Phase-5 VisualizerHost path
# (`GameFlow.pending_visualizer` → game.gd `_apply_visualizer_config`).
class_name CampaignNav
extends RefCounted

# Reserved GameFlow.State value for the campaign page. The existing enum ends at
# CHALLENGES = 16, so CAMPAIGN = 17 is the next appended value (SPEC §11). When
# the lead adds `CAMPAIGN` to the enum it MUST equal 17 so this reserved int and
# the registered view line up (see docs/CAMPAIGNS_CLIENT.md).
const STATE_CAMPAIGN := 17

const CAMPAIGN_SCENE := "res://scenes/campaign/campaign_page.tscn"

# The real GameFlow var name once the lead adds it; until then we fall back to a
# metadata slot of the same name so the handoff works unchanged.
const PENDING_CAMPAIGN_ID := "pending_campaign_id"
# GameFlow metadata flag marking that we've already registered the view (idempotent).
const _META_REGISTERED := "_campaign_view_registered"

# Register the campaign page view on GameFlow (idempotent). Safe to call from a
# home-row widget's _ready so the seam self-arms; the lead may also call it once
# in boot.gd. No-op if already registered.
static func ensure_registered(game_flow: Object) -> void:
	if game_flow == null:
		return
	if game_flow.has_meta(_META_REGISTERED):
		return
	if game_flow.has_method("register_view"):
		game_flow.register_view(STATE_CAMPAIGN, CAMPAIGN_SCENE)
	game_flow.set_meta(_META_REGISTERED, true)

# Navigate to the campaign page for `campaign_id`, mirroring the Phase-3/4
# pending_* handoff (set the pending id, then to_state). Returns false on bad input.
static func open_campaign(game_flow: Object, campaign_id: String) -> bool:
	if game_flow == null or campaign_id.strip_edges() == "":
		return false
	ensure_registered(game_flow)
	set_pending_campaign_id(game_flow, campaign_id)
	game_flow.to_state(STATE_CAMPAIGN)
	return true

# Store the pending campaign id — on the real GameFlow var when it exists, else
# on a metadata slot of the same name (transparent to callers).
static func set_pending_campaign_id(game_flow: Object, campaign_id: String) -> void:
	if game_flow == null:
		return
	if _has_property(game_flow, PENDING_CAMPAIGN_ID):
		game_flow.set(PENDING_CAMPAIGN_ID, campaign_id)
	else:
		game_flow.set_meta(PENDING_CAMPAIGN_ID, campaign_id)

# Read + return the pending campaign id ("" when none). Prefers the real var.
static func get_pending_campaign_id(game_flow: Object) -> String:
	if game_flow == null:
		return ""
	if _has_property(game_flow, PENDING_CAMPAIGN_ID):
		return str(game_flow.get(PENDING_CAMPAIGN_ID))
	if game_flow.has_meta(PENDING_CAMPAIGN_ID):
		return str(game_flow.get_meta(PENDING_CAMPAIGN_ID))
	return ""

# Clear the pending campaign id (on return to the home/discover screen).
static func clear_pending_campaign_id(game_flow: Object) -> void:
	if game_flow == null:
		return
	if _has_property(game_flow, PENDING_CAMPAIGN_ID):
		game_flow.set(PENDING_CAMPAIGN_ID, "")
	elif game_flow.has_meta(PENDING_CAMPAIGN_ID):
		game_flow.remove_meta(PENDING_CAMPAIGN_ID)

# ===========================================================================
# Campaign → gameplay handoff (SPEC §4/§7/§11).
#
# Starts `track` of `campaign` at `difficulty`, reusing the Phase-5 handoff vars
# the gameplay scene already reads:
#   * pending_song_id   — the catalog/song-detail handoff var (song to load),
#   * pending_difficulty — the chart to autostart,
#   * pending_visualizer — the {mode,intensity,palette} dict game.gd feeds
#     VisualizerHost (Phase 5). We RESOLVE the campaign's per-song override here
#     (track override > campaign default > {} brand/song default) via
#     CampaignDTO.resolve_visualizer, so a campaign's per-song visualizer override
#     flows through the existing VisualizerHost path with NO change to game.gd.
#
# All three vars are EXISTING GameFlow fields (not new), so this touches no
# lead-owned file — it only sets public fields and calls to_state(PLAYING).
# ===========================================================================
static func play_track(game_flow: Object, campaign, track, difficulty: String) -> bool:
	if game_flow == null or track == null:
		return false
	var song_id: String = track.song_id() if track.has_method("song_id") else ""
	if song_id == "":
		return false
	if _has_property(game_flow, "pending_song_id"):
		game_flow.set("pending_song_id", song_id)
	if _has_property(game_flow, "pending_difficulty"):
		game_flow.set("pending_difficulty", difficulty)
	if _has_property(game_flow, "pending_visualizer"):
		game_flow.set("pending_visualizer", CampaignDTO.resolve_visualizer(campaign, track))
	# PLAYING is state 7 in the existing enum; use the named constant when present.
	var playing_state := 7
	game_flow.to_state(playing_state)
	return true

# ---- internals ------------------------------------------------------------

static func _has_property(obj: Object, name: String) -> bool:
	for p in obj.get_property_list():
		if p.get("name", "") == name:
			return true
	return false
