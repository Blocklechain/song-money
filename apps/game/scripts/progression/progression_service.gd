# ProgressionService — the game-side typed facade over player progression,
# achievements and challenges (SPEC §9, Phase 5). A screen instances it
# (`ProgressionService.new()`), the same way the Phase-4 Session/Leaderboard
# services are instanced (project.godot autoload registration is lead-owned, so
# Phase-5 facades are plain `class_name` classes — no autoload added).
#
# It wraps the `Api` autoload's four Phase-5 READ endpoints and returns parsed
# ProgressionDTO mirrors. It is READ-ONLY by design: progression is SERVER-
# AUTHORITATIVE and awarded ONLY on an ACCEPTED ranked submission (SPEC §9/§16),
# so there is no "grant XP / set rank" method here — nothing the client calls can
# move progression (no pay-to-win / no gambling — SPEC §9/§10). The one award a
# client ever sees rides back inside the `Api.submit_score` response; `parse_award`
# just PARSES that server-decided result so the results screen can animate it.
#
# Network methods are coroutines — always `await`. In OFFLINE/FIXTURE mode they
# resolve without suspending (bundled fixtures), so headless suites are
# deterministic.
class_name ProgressionService
extends RefCounted

var _api: Node = null
var _last_error: String = ""
var _last_code: String = ""
var _last_source: int = ApiResult.Source.NETWORK

# Inject the Api gateway (defaults to the `Api` autoload; a test can pass a stub).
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

# The signed-in player's own progression (GET /progression/me). Returns a
# ProgressionDTO.ProgressionResponse, or null on failure (see last_error/code).
func fetch_me() -> ProgressionDTO.ProgressionResponse:
	var res: ApiResult = await _api.get_progression()
	if not _ok(res):
		return null
	return ProgressionDTO.ProgressionResponse.from_dict(res.data)

# A public profile's progression by handle (GET /progression/:handle).
func fetch_player(handle: String) -> ProgressionDTO.ProgressionResponse:
	var res: ApiResult = await _api.get_player_progression(handle)
	if not _ok(res):
		return null
	return ProgressionDTO.ProgressionResponse.from_dict(res.data)

# The achievement catalog + the caller's unlock state (GET /achievements).
func fetch_achievements() -> ProgressionDTO.AchievementsResponse:
	var res: ApiResult = await _api.get_achievements()
	if not _ok(res):
		return null
	return ProgressionDTO.AchievementsResponse.from_dict(res.data)

# The current daily + weekly challenges (GET /challenges).
func fetch_challenges() -> ProgressionDTO.ChallengesResponse:
	var res: ApiResult = await _api.get_challenges()
	if not _ok(res):
		return null
	return ProgressionDTO.ChallengesResponse.from_dict(res.data)

# ---- The one award the client reads (never writes) ------------------------

# Parse the SERVER-decided progression award echoed inside a `submit_score`
# response's `progression_award` field (SPEC §9/§16). READ-ONLY: this computes
# nothing and grants nothing — it only shapes what the server returned so the
# results screen can show the XP gain / level-up / new stars. Returns null when
# the submission carried no award (e.g. a flagged submission, which never awards).
static func parse_award(submission_response: Dictionary) -> ProgressionDTO.ProgressionAwardResult:
	var award := DtoUtil.obj(submission_response, "progression_award")
	if award.is_empty():
		return null
	return ProgressionDTO.ProgressionAwardResult.from_dict(award)

# ---- Pure display helpers (delegate to the mirrored curve) ----------------
# Let a screen draw the XP bar / rank badge without a round-trip; identical math
# to the server (ProgressionDTO ports the contract constants).

static func level_for_xp(xp: int) -> int:
	return ProgressionDTO.level_for_xp(xp)

static func rank_for_level(level: int) -> String:
	return ProgressionDTO.rank_tier_for_level(level)

static func level_progress(xp: int) -> float:
	var span := ProgressionDTO.xp_for_level(xp)
	if span <= 0:
		return 1.0   # max level
	return clampf(float(ProgressionDTO.xp_into_level(xp)) / float(span), 0.0, 1.0)

# ---- internals ------------------------------------------------------------

func _ok(res: ApiResult) -> bool:
	if res == null:
		_last_error = "no response"
		_last_code = "internal"
		_last_source = ApiResult.Source.CLIENT
		return false
	_last_source = res.source
	if res.ok:
		_last_error = ""
		_last_code = ""
		return true
	_last_error = res.message
	_last_code = res.code
	return false

func _resolve_api() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and loop.root != null:
		return loop.root.get_node_or_null(^"Api")
	return null
