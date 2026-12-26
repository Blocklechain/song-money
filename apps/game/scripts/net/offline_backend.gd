# OfflineBackend — DEV / FIXTURE-ONLY stand-in for the song.money API.
#
# ============================================================================
# THIS IS NOT THE SERVER AND IS NOT AUTHORITATIVE.
# ============================================================================
# It lets the game run headlessly and offline (CI, no cloud creds — SPEC §25)
# by serving BUNDLED FIXTURES for read endpoints and by simulating ONLY the
# FREE-GRANT token economy (SPEC §10: 100 free unlock tokens on signup, 1 spent
# per unique unlock, replays never recharge). Every response it returns is
# tagged ApiResult.Source.FIXTURE so the UI/logs can label it honestly.
#
# It DELIBERATELY REFUSES the IAP path: a real Apple purchase can only be
# verified server-side (SPEC §10), so `validate_purchase` here returns an error,
# never a fabricated "granted". Purchases are exercised against a live server +
# StoreKit, never mocked as success.
class_name OfflineBackend
extends RefCounted

# Free signup grants (SPEC §10). Upload grant included for parity; the game is
# player-facing so the unlock grant is what matters for Phase-3 acceptance.
const FREE_UNLOCK_GRANT := 100
const FREE_UPLOAD_GRANT := 10

# Simulated free-grant economy (FREE tokens only — never purchased credit).
var _unlock_free: int = FREE_UNLOCK_GRANT
var _upload_free: int = FREE_UPLOAD_GRANT
var _unlocked: Dictionary = {}   # song_id -> source string
var _fixtures: Dictionary = {}   # path-key -> parsed JSON (lazy cache)

# World Tour offline board (FIXTURE stand-in for migration 0011 + the tour API).
# Lets the board play fully in dev / headless with no server. Not time-accurate
# (energy does not regen on a clock here) — honest FIXTURE behavior.
var _tour_board: Dictionary = {}
var _tour_energy: Dictionary = {}
var _tour_chests: Array = []      # [{id,tier,city_id,source,opened}]
var _tour_chest_seq: int = 0
var _tour_moves_seen: Dictionary = {}   # nonce -> result (idempotency)
# Async PvP-lite fixtures.
var _tour_challenges: Array = []        # [{id,owner_id,song_id,difficulty,city_id,score,grade}]
var _tour_challenge_seq: int = 0
var _tour_coop: Dictionary = {}         # event_id -> {id,name,target,progress,...}

# Restore the pristine signup-grant state (used by tests between cases).
func reset() -> void:
	_unlock_free = FREE_UNLOCK_GRANT
	_upload_free = FREE_UPLOAD_GRANT
	_unlocked.clear()
	_tour_board.clear()
	_tour_energy.clear()
	_tour_chests.clear()
	_tour_chest_seq = 0
	_tour_moves_seen.clear()
	_tour_challenges.clear()
	_tour_challenge_seq = 0
	_tour_coop.clear()

# ---------------------------------------------------------------------------
# Fixture loading
# ---------------------------------------------------------------------------
func _fixture(name: String) -> Variant:
	if _fixtures.has(name):
		return _fixtures[name]
	var path := "%s/%s.json" % [ApiConfig.FIXTURES_DIR, name]
	if not FileAccess.file_exists(path):
		push_warning("OfflineBackend: missing fixture %s" % path)
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	_fixtures[name] = parsed
	return parsed

# Deep-ish copy so callers (and the economy overlay) never mutate the cache.
func _dup(v: Variant) -> Variant:
	if v is Dictionary:
		return (v as Dictionary).duplicate(true)
	if v is Array:
		return (v as Array).duplicate(true)
	return v

# ---------------------------------------------------------------------------
# Read endpoints (fixtures, with the live unlock overlay applied)
# ---------------------------------------------------------------------------

# GET /catalog — filter/sort the fixture list by the (already-parsed) query.
func catalog_list(query: Dictionary) -> ApiResult:
	var raw = _fixture("catalog_list")
	if not (raw is Dictionary):
		return ApiResult.client_error("internal", "offline catalog fixture unavailable")
	var page: Dictionary = _dup(raw)
	var items: Array = page.get("items", [])
	var out: Array = []
	var q := str(query.get("q", "")).to_lower()
	var genre := str(query.get("genre", ""))
	var difficulty := str(query.get("difficulty", ""))
	var want_unlocked = query.get("unlocked", null)   # bool or null
	var want_free = query.get("free_to_unlock", null) # bool or null
	for it in items:
		if not (it is Dictionary):
			continue
		_overlay_unlock(it)
		if q != "" and not (str(it.get("title", "")).to_lower().contains(q) \
				or str(it.get("artist", {}).get("display_name", "")).to_lower().contains(q)):
			continue
		if genre != "" and str(it.get("genre", "")) != genre:
			continue
		if difficulty != "" and not (it.get("difficulties", []) as Array).has(difficulty):
			continue
		if want_unlocked is bool and bool(it.get("unlock", {}).get("unlocked", false)) != want_unlocked:
			continue
		if want_free is bool and bool(it.get("unlock", {}).get("free_to_unlock", false)) != want_free:
			continue
		out.append(it)
	_sort_items(out, str(query.get("sort", CatalogDTO.SORT_TRENDING)))
	page["items"] = out
	page["nextCursor"] = null
	return ApiResult.success(200, page, ApiResult.Source.FIXTURE)

func _sort_items(items: Array, sort: String) -> void:
	match sort:
		CatalogDTO.SORT_TITLE:
			items.sort_custom(func(a, b): return str(a.get("title", "")) < str(b.get("title", "")))
		CatalogDTO.SORT_ARTIST:
			items.sort_custom(func(a, b): return str(a.get("artist", {}).get("display_name", "")) < str(b.get("artist", {}).get("display_name", "")))
		CatalogDTO.SORT_NEWEST:
			items.sort_custom(func(a, b): return str(a.get("published_at", "")) > str(b.get("published_at", "")))
		_:
			# trending / popularity / most_played — by popularity score desc.
			items.sort_custom(func(a, b): return int(a.get("popularity", {}).get("score", 0)) > int(b.get("popularity", {}).get("score", 0)))

# GET /catalog/:id
func catalog_detail(song_id: String) -> ApiResult:
	var raw = _fixture("catalog_detail")
	if not (raw is Dictionary):
		return ApiResult.client_error("internal", "offline detail fixture unavailable")
	var detail: Dictionary = _dup(raw)
	# Bind the requested id so any song id resolves deterministically offline.
	detail["song_id"] = song_id
	_overlay_unlock(detail)
	return ApiResult.success(200, detail, ApiResult.Source.FIXTURE)

# GET /catalog/:id/preview
func catalog_preview(song_id: String) -> ApiResult:
	var raw = _fixture("catalog_preview")
	if not (raw is Dictionary):
		return ApiResult.client_error("internal", "offline preview fixture unavailable")
	var prev: Dictionary = _dup(raw)
	prev["song_id"] = song_id
	return ApiResult.success(200, prev, ApiResult.Source.FIXTURE)

# GET /iap/products
func store_products() -> ApiResult:
	var raw = _fixture("store_products")
	if not (raw is Dictionary):
		return ApiResult.client_error("internal", "offline store fixture unavailable")
	return ApiResult.success(200, _dup(raw), ApiResult.Source.FIXTURE)

# GET /entitlements
func entitlements() -> ApiResult:
	var raw = _fixture("entitlements")
	if not (raw is Dictionary):
		return ApiResult.success(200, {"entitlements": []}, ApiResult.Source.FIXTURE)
	return ApiResult.success(200, _dup(raw), ApiResult.Source.FIXTURE)

# POST /auth/signin — offline, returns a labelled dev session (no real auth).
func signin() -> ApiResult:
	var raw = _fixture("auth")
	if not (raw is Dictionary):
		return ApiResult.client_error("internal", "offline auth fixture unavailable")
	return ApiResult.success(200, _dup(raw), ApiResult.Source.FIXTURE)

# ---------------------------------------------------------------------------
# Economy (FREE-GRANT tokens only — SPEC §10)
# ---------------------------------------------------------------------------

# GET /wallet — computed from the simulated free-grant economy.
func wallet() -> ApiResult:
	return ApiResult.success(200, _wallet_dict(), ApiResult.Source.FIXTURE)

func _wallet_dict() -> Dictionary:
	return {
		"upload": _balance_dict(WalletDTO.KIND_UPLOAD, _upload_free, 0),
		"unlock": _balance_dict(WalletDTO.KIND_UNLOCK, _unlock_free, 0),
		"entitlements": [],
		"updated_at": Time.get_datetime_string_from_system(true) + "Z",
	}

func _balance_dict(kind: String, free_bal: int, purchased: int) -> Dictionary:
	return {
		"kind": kind,
		"free_balance": free_bal,
		"purchased_balance": purchased,
		"total": free_bal + purchased,
	}

# POST /unlocks — spend ONE free unlock token (idempotent per song; replays
# never recharge — SPEC §10). Draws from the free bucket only in offline sim.
func unlock(song_id: String) -> ApiResult:
	if song_id == "":
		return ApiResult.failure(400, "bad_request", "song_id required", ApiResult.Source.FIXTURE)
	if _unlocked.has(song_id):
		# Idempotent replay — NO token spent.
		return ApiResult.success(200, _unlock_result(song_id, true), ApiResult.Source.FIXTURE)
	if _unlock_free <= 0:
		return ApiResult.failure(422, "unprocessable", "insufficient unlock tokens", ApiResult.Source.FIXTURE)
	_unlock_free -= 1
	_unlocked[song_id] = CatalogDTO.UNLOCK_SOURCE_TOKEN
	return ApiResult.success(201, _unlock_result(song_id, false), ApiResult.Source.FIXTURE)

func _unlock_result(song_id: String, already: bool) -> Dictionary:
	return {
		"song_id": song_id,
		"unlocked": true,
		"source": _unlocked.get(song_id, CatalogDTO.UNLOCK_SOURCE_TOKEN),
		"already_unlocked": already,
		"unlock_balance": _balance_dict(WalletDTO.KIND_UNLOCK, _unlock_free, 0),
		"created_at": Time.get_datetime_string_from_system(true) + "Z",
	}

func is_unlocked(song_id: String) -> bool:
	return _unlocked.has(song_id)

func unlock_token_balance() -> int:
	return _unlock_free

# Apply the live unlock overlay onto a fixture song/detail dict so the caller
# sees their own unlock state (SPEC §8 "unlock reflects the caller").
func _overlay_unlock(song: Dictionary) -> void:
	var sid := str(song.get("song_id", ""))
	if not (song.get("unlock", null) is Dictionary):
		song["unlock"] = {"unlocked": false, "source": null, "free_to_unlock": false}
	if _unlocked.has(sid):
		song["unlock"]["unlocked"] = true
		song["unlock"]["source"] = _unlocked[sid]

# ===========================================================================
# World Tour offline board (FIXTURE). Mirrors migration 0011's Synthwave City
# and the tour API shapes closely enough for dev + headless play.
# ===========================================================================

const _TOUR_TILES := [
	{"type": "start"},
	{"type": "venue"}, {"type": "rep", "amount": 5},
	{"type": "venue"}, {"type": "chest", "tier": "common"},
	{"type": "venue"}, {"type": "event", "effect": "rep_x2"},
	{"type": "venue"}, {"type": "rep", "amount": 10},
	{"type": "fork"},
	{"type": "venue"}, {"type": "chest", "tier": "rare"},
	{"type": "venue"}, {"type": "headliner", "difficulty": "hard"},
]
const _TOUR_MILESTONES := [
	{"index": 1, "rep": 30, "tier": "common"},
	{"index": 2, "rep": 70, "tier": "rare"},
	{"index": 3, "rep": 100, "tier": "epic"},
]
const _TOUR_CHEST_ODDS := {
	"common": {"encores": [1, 2, 3], "unlock_token_pct": 10},
	"rare": {"encores": [3, 4, 5], "unlock_token_pct": 30},
	"epic": {"encores": [5, 8, 10], "unlock_token_pct": 60},
	"headliner": {"encores": [8, 12, 16], "unlock_token_pct": 80},
}

func _tour_city_dict() -> Dictionary:
	return {
		"id": "synthwave_city", "name": "Synthwave City", "tier": 1, "min_level": 1,
		"theme": {"palette": {"primary": "#7c3aed", "secondary": "#06b6d4", "accent": "#ec4899", "bg": "#0b0121"},
			"music_bed": "bed_synthwave_city", "vfx": "neon_grid"},
		"tiles": _TOUR_TILES.duplicate(true),
		"milestone_target": 100,
		"reward_table": {"milestones": _TOUR_MILESTONES.duplicate(true), "chest_odds": _TOUR_CHEST_ODDS.duplicate(true)},
	}

func _tour_ensure() -> void:
	if _tour_energy.is_empty():
		_tour_energy = {"encores": 30, "cap": 30, "regen_seconds": 360, "next_at": null, "full_at": null}
	if _tour_board.is_empty():
		_tour_board = {"city_id": "synthwave_city", "position": 0, "rep": 0,
			"milestones_claimed": 0, "headliner_cleared": false, "cities_cleared": 0, "rng_seed": 777}

func _tour_unopened_chests() -> Array:
	var out: Array = []
	for c in _tour_chests:
		if not c.get("opened", false):
			out.append({"id": c["id"], "tier": c["tier"], "city_id": c["city_id"], "source": c["source"]})
	return out

func tour_cities() -> ApiResult:
	return ApiResult.success(200, {"cities": [_tour_city_dict()]}, ApiResult.Source.FIXTURE)

func tour_sync() -> ApiResult:
	_tour_ensure()
	return ApiResult.success(200, {
		"energy": _tour_energy.duplicate(true),
		"board": _tour_board.duplicate(true),
		"chests": _tour_unopened_chests(),
	}, ApiResult.Source.FIXTURE)

func tour_move(nonce: int, tap_accuracy: float) -> ApiResult:
	_tour_ensure()
	if _tour_moves_seen.has(nonce):
		return ApiResult.success(200, _tour_moves_seen[nonce], ApiResult.Source.FIXTURE)
	if int(_tour_energy["encores"]) < 1:
		return ApiResult.failure(422, "unprocessable", "insufficient energy", ApiResult.Source.FIXTURE)
	var steps := TourRoll.roll_steps(int(_tour_board["rng_seed"]), nonce, tap_accuracy)
	var pos := TourRoll.next_position(int(_tour_board["position"]), steps, _TOUR_TILES.size())
	_tour_energy["encores"] = int(_tour_energy["encores"]) - 1
	_tour_board["position"] = pos
	var result := {"duplicate": false, "steps": steps, "position": pos,
		"tile": _TOUR_TILES[pos], "energy": _tour_energy.duplicate(true)}
	_tour_moves_seen[nonce] = result
	return ApiResult.success(200, result, ApiResult.Source.FIXTURE)

# Offline gigs lack a server submission, so grade a clean "A medium" from the
# landed tile (honest FIXTURE approximation): +Rep, maybe a chest, clear a headliner.
func tour_resolve_gig(submission_id: String) -> ApiResult:
	_tour_ensure()
	var tile: Dictionary = _TOUR_TILES[int(_tour_board["position"])]
	var is_headliner: bool = String(tile.get("type", "")) == "headliner"
	var rep := 40
	_tour_board["rep"] = int(_tour_board["rep"]) + rep
	var chest_tier: String = "headliner" if is_headliner else "common"
	var chest_id := _tour_add_chest(chest_tier, "gig:" + submission_id)
	if is_headliner:
		_tour_board["headliner_cleared"] = true
	return ApiResult.success(200, {"duplicate": false, "rep": _tour_board["rep"],
		"chest_id": chest_id, "reward": {"rep": rep, "chest_tier": chest_tier, "is_headliner": is_headliner}},
		ApiResult.Source.FIXTURE)

func _tour_add_chest(tier: String, source: String) -> String:
	_tour_chest_seq += 1
	var id := "offl-chest-%d" % _tour_chest_seq
	_tour_chests.append({"id": id, "tier": tier, "city_id": "synthwave_city", "source": source, "opened": false})
	return id

func tour_open_chest(chest_id: String) -> ApiResult:
	_tour_ensure()
	for c in _tour_chests:
		if c["id"] == chest_id:
			if c.get("opened", false):
				return ApiResult.success(200, {"duplicate": true, "result": c.get("opened_result", {})}, ApiResult.Source.FIXTURE)
			var odds: Dictionary = _TOUR_CHEST_ODDS.get(c["tier"], _TOUR_CHEST_ODDS["common"])
			var pool: Array = odds["encores"]
			var st := TourRoll.seed_state(hash(chest_id) & 0xFFFFFFFF)
			var encores: int = pool[int(floor(TourRoll.next_(st) * pool.size())) % pool.size()]
			var tokens := 1 if (TourRoll.next_(st) * 100.0) < float(odds["unlock_token_pct"]) else 0
			_tour_energy["encores"] = mini(int(_tour_energy["cap"]), int(_tour_energy["encores"]) + encores)
			if tokens > 0:
				_unlock_free += tokens
			var res := {"tier": c["tier"], "encores": encores, "unlock_tokens": tokens}
			c["opened"] = true
			c["opened_result"] = res
			return ApiResult.success(200, {"duplicate": false, "tier": c["tier"], "reward": res}, ApiResult.Source.FIXTURE)
	return ApiResult.failure(404, "not_found", "no such chest", ApiResult.Source.FIXTURE)

func tour_claim_milestone(index: int) -> ApiResult:
	_tour_ensure()
	for m in _TOUR_MILESTONES:
		if int(m["index"]) == index:
			if int(_tour_board["rep"]) < int(m["rep"]):
				return ApiResult.failure(422, "unprocessable", "milestone locked", ApiResult.Source.FIXTURE)
			var chest_id := _tour_add_chest(m["tier"], "milestone:%d" % index)
			_tour_board["milestones_claimed"] = maxi(int(_tour_board["milestones_claimed"]), index)
			return ApiResult.success(200, {"duplicate": false, "chest_id": chest_id}, ApiResult.Source.FIXTURE)
	return ApiResult.failure(404, "not_found", "no such milestone", ApiResult.Source.FIXTURE)

func tour_travel() -> ApiResult:
	_tour_ensure()
	if not bool(_tour_board["headliner_cleared"]):
		return ApiResult.failure(422, "unprocessable", "beat the headliner first", ApiResult.Source.FIXTURE)
	_tour_board["position"] = 0
	_tour_board["rep"] = 0
	_tour_board["milestones_claimed"] = 0
	_tour_board["headliner_cleared"] = false
	_tour_board["cities_cleared"] = int(_tour_board["cities_cleared"]) + 1
	_tour_board["rng_seed"] = (int(_tour_board["rng_seed"]) * 1103515245 + 12345) & 0xFFFFFFFF
	return ApiResult.success(200, {"duplicate": false, "city_id": "synthwave_city",
		"cities_cleared": _tour_board["cities_cleared"]}, ApiResult.Source.FIXTURE)

# ===========================================================================
# World Tour async PvP-lite (FIXTURE). In-memory challenges + a co-op meter so
# the PvP mechanism works in dev/headless. Offline has no verified submissions,
# so scores are deterministic pseudo-values (honest FIXTURE behavior).
# ===========================================================================

func _tour_pvp_ensure() -> void:
	if _tour_coop.is_empty():
		_tour_coop = {"neon_nights": {"id": "neon_nights", "name": "Neon Nights",
			"target": 100, "progress": 20, "reward": {}, "active": true}}
	if _tour_challenges.is_empty():
		# One seeded rival so ghost races have a target to chase.
		_tour_challenge_seq += 1
		_tour_challenges.append({"id": "rival-1", "owner_id": "rival", "song_id": "fixture",
			"difficulty": "medium", "city_id": "synthwave_city", "score": 820000, "grade": "A"})

func _tour_pseudo_score(submission_id: String) -> int:
	# Deterministic 600k..1.0M from the id, standing in for a verified score.
	var st := TourRoll.seed_state(hash(submission_id) & 0xFFFFFFFF)
	return 600000 + int(TourRoll.next_(st) * 400000.0)

func tour_post_challenge(submission_id: String, _expires_in_hours: int = 48) -> ApiResult:
	_tour_pvp_ensure()
	_tour_challenge_seq += 1
	var id := "offl-ch-%d" % _tour_challenge_seq
	var score := _tour_pseudo_score(submission_id)
	_tour_challenges.append({"id": id, "owner_id": "me", "song_id": "fixture",
		"difficulty": "medium", "city_id": "synthwave_city", "score": score, "grade": "A"})
	return ApiResult.success(200, {"id": id, "score": score, "grade": "A", "song_id": "fixture"},
		ApiResult.Source.FIXTURE)

func tour_list_challenges(_song_id: String = "", _city_id: String = "") -> ApiResult:
	_tour_pvp_ensure()
	return ApiResult.success(200, {"challenges": _tour_challenges.duplicate(true)}, ApiResult.Source.FIXTURE)

func tour_record_attempt(challenge_id: String, submission_id: String) -> ApiResult:
	_tour_pvp_ensure()
	var target := -1
	for c in _tour_challenges:
		if c["id"] == challenge_id:
			target = int(c["score"]); break
	if target < 0:
		return ApiResult.failure(404, "not_found", "no such challenge", ApiResult.Source.FIXTURE)
	var score := _tour_pseudo_score(submission_id)
	return ApiResult.success(200, {"won": score >= target, "target": target, "score": score},
		ApiResult.Source.FIXTURE)

func tour_list_coop() -> ApiResult:
	_tour_pvp_ensure()
	return ApiResult.success(200, {"events": _tour_coop.values()}, ApiResult.Source.FIXTURE)

func tour_contribute_coop(event_id: String, submission_id: String) -> ApiResult:
	_tour_pvp_ensure()
	if not _tour_coop.has(event_id):
		return ApiResult.failure(404, "not_found", "no such event", ApiResult.Source.FIXTURE)
	# grade-weighted: offline treats every gig as an "A" (+5), like the server map.
	var ev: Dictionary = _tour_coop[event_id]
	ev["progress"] = int(ev["progress"]) + 5
	return ApiResult.success(200, {"progress": ev["progress"], "target": ev["target"],
		"complete": int(ev["progress"]) >= int(ev["target"])}, ApiResult.Source.FIXTURE)
