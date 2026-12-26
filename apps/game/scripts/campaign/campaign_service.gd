# CampaignService — the game-side typed, READ-ONLY facade over artist campaigns
# (SPEC §11). A screen/home-row instances it (`CampaignService.new()`), the same
# way the Phase-4/5 Session/Leaderboard/Progression facades are instanced
# (project.godot autoload registration is lead-owned, so Phase-6 facades are
# plain `class_name` classes — no autoload added).
#
# It mirrors the ProgressionService/CatalogService shape: a thin facade that
# fetches and parses into CampaignDTO mirrors so scenes consume typed objects,
# never raw JSON. It is READ-ONLY by design — campaigns are SERVER-AUTHORITATIVE
# and auto-activate/expire by SERVER time (SPEC §11); nothing here can create,
# activate, expire, join or score a campaign.
#
# TRANSPORT SEAM (rootLevelNeed): the `Api` autoload does not yet expose campaign
# endpoints (adding them edits the lead-owned autoload). Until it does, this
# facade:
#   * uses the injected Api's campaign methods when they exist (`has_method`), so
#     wiring the real endpoints later needs NO change here; and
#   * otherwise serves BUNDLED FIXTURES from res://scripts/campaign/fixtures,
#     clearly labelled Source.FIXTURE — exactly like the catalog/leaderboard/
#     progression offline reads, so the campaign page + home rows render in
#     headless/offline dev.
# The documented Api additions are in docs/CAMPAIGNS_CLIENT.md.
#
# Network methods are coroutines — always `await`. In OFFLINE/FIXTURE mode (or
# when the Api lacks the endpoint) they resolve from bundled fixtures without
# suspending, so headless suites are deterministic.
class_name CampaignService
extends RefCounted

const FIXTURES_DIR := "res://scripts/campaign/fixtures"

# Api method names this facade will call when the autoload provides them.
const API_LIST := "get_campaigns"
const API_DETAIL := "get_campaign"
const API_LEADERBOARD := "get_campaign_leaderboard"

var _api: Node = null
var _last_error: String = ""
var _last_code: String = ""
var _last_source: int = ApiResult.Source.FIXTURE

# Inject the Api gateway (defaults to the `Api` autoload; a test can pass a stub
# or null to force the bundled-fixture path).
func _init(api: Node = null) -> void:
	_api = api if api != null else _resolve_api()

func last_error() -> String:
	return _last_error

func last_code() -> String:
	return _last_code

func last_source() -> int:
	return _last_source

# True when the most recent fetch was served from a bundled fixture (so a screen
# can honestly label offline/dev data — SPEC honesty rule).
func last_was_fixture() -> bool:
	return _last_source == ApiResult.Source.FIXTURE

# ---- Reads ----------------------------------------------------------------

# Active campaigns for the home rows + list (GET /campaigns?status=active).
# Returns a CampaignDTO.ListResponse (empty list on failure, never null, so a
# home row degrades to "no campaigns" rather than crashing).
func fetch_active_campaigns() -> CampaignDTO.ListResponse:
	var res := await _fetch(API_LIST, [{"status": CampaignDTO.STATUS_ACTIVE}], "campaigns_active")
	if not _ok(res):
		return CampaignDTO.ListResponse.new()
	return CampaignDTO.ListResponse.from_dict(res.data)

# Full detail for one campaign (GET /campaigns/:id) — the campaign page payload.
# Returns a CampaignDTO.Campaign, or null on failure (see last_error/code).
func fetch_campaign(campaign_id: String) -> CampaignDTO.Campaign:
	if campaign_id.strip_edges() == "":
		_set_client_error("unprocessable", "campaign id required")
		return null
	var res := await _fetch(API_DETAIL, [campaign_id], "campaign_detail")
	if not _ok(res):
		return null
	var c := CampaignDTO.Campaign.from_detail(res.data)
	# The fixture is for cmp_1111; stamp the requested id so a caller's handoff
	# stays consistent when reading the bundled detail for another id in dev.
	if res.source == ApiResult.Source.FIXTURE and c.id != campaign_id:
		c.id = campaign_id
	return c

# A campaign-specific leaderboard (SPEC §11). Reuses the Phase-4 LeaderboardDTO
# page shape (campaign boards are the same ranked-row contract, scoped to the
# campaign's songs). `difficulty` "" ranks across difficulties. Returns a
# LeaderboardDTO.Page, or null on failure.
func fetch_campaign_leaderboard(campaign_id: String, difficulty: String = "") -> LeaderboardDTO.Page:
	if campaign_id.strip_edges() == "":
		_set_client_error("unprocessable", "campaign id required")
		return null
	var query := {}
	if Difficulty.is_valid(difficulty):
		query["difficulty"] = difficulty
	var res := await _fetch(API_LEADERBOARD, [campaign_id, query], "campaign_leaderboard")
	if not _ok(res):
		return null
	return LeaderboardDTO.Page.from_dict(res.data)

# ---- transport seam -------------------------------------------------------

# Call the Api method when the autoload provides it AND we're not forced offline;
# otherwise serve the bundled fixture. Keeps every call site identical to the
# ProgressionService pattern while the real endpoints are still pending.
func _fetch(method_name: String, args: Array, fixture_name: String) -> ApiResult:
	if _can_use_api(method_name):
		var res = await _api.callv(method_name, args)
		if res is ApiResult:
			return res
		# A misbehaving stub — degrade to the fixture rather than crash.
	return _fixture(fixture_name)

func _can_use_api(method_name: String) -> bool:
	if _api == null or not _api.has_method(method_name):
		return false
	# Respect an explicit offline flag if the Api exposes one (catalog/leaderboard
	# reads serve fixtures offline — campaigns do the same).
	if _api.has_method("is_offline") and _api.is_offline():
		return false
	return true

# Load a bundled fixture JSON object as a Source.FIXTURE ApiResult (mirrors
# ApiClient._offline_fixture). A missing/invalid fixture degrades to a labelled
# client error rather than crashing a scene.
func _fixture(name: String) -> ApiResult:
	var path := "%s/%s.json" % [FIXTURES_DIR, name]
	if not FileAccess.file_exists(path):
		return ApiResult.client_error("not_found", "campaign fixture missing: %s" % name)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ApiResult.client_error("internal", "could not open campaign fixture: %s" % name)
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		return ApiResult.success(200, parsed, ApiResult.Source.FIXTURE)
	return ApiResult.client_error("internal", "campaign fixture is not a JSON object: %s" % name)

# ---- internals ------------------------------------------------------------

func _ok(res: ApiResult) -> bool:
	if res == null:
		_set_client_error("internal", "no response")
		return false
	_last_source = res.source
	if res.ok:
		_last_error = ""
		_last_code = ""
		return true
	_last_error = res.message
	_last_code = res.code
	return false

func _set_client_error(code: String, message: String) -> void:
	_last_code = code
	_last_error = message
	_last_source = ApiResult.Source.CLIENT

func _resolve_api() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and loop.root != null:
		return loop.root.get_node_or_null(^"Api")
	return null
