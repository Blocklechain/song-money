# campaign_service_test.gd — the Phase-6 READ-ONLY campaign facade (SPEC §11/§23).
# Exercises both transport paths of the facade:
#   * the bundled-fixture path (the Api autoload has no campaign endpoints yet),
#     proving the campaign page + home rows render in headless/offline dev; and
#   * the Api path (a stub exposing the endpoints), proving wiring the real
#     endpoints later needs NO change to the facade.
extends TestBase

# A stub Api node exposing the three campaign endpoints, so the facade's
# has_method() transport seam uses them instead of the fixtures.
class FakeApi:
	extends Node
	var calls: Array = []
	func is_offline() -> bool:
		return false
	func get_campaigns(query: Dictionary) -> ApiResult:
		calls.append(["list", query])
		return ApiResult.success(200, {
			"server_time": "2026-03-01T00:00:00Z",
			"campaigns": [{"id": "net_1", "title": "From Network", "featured": true, "status": "active"}],
		}, ApiResult.Source.NETWORK)
	func get_campaign(id: String) -> ApiResult:
		calls.append(["detail", id])
		return ApiResult.success(200, {"id": id, "title": "Net Detail", "status": "active"}, ApiResult.Source.NETWORK)
	func get_campaign_leaderboard(id: String, query: Dictionary) -> ApiResult:
		calls.append(["lb", id, query])
		return ApiResult.success(200, {"scope": "song", "entries": []}, ApiResult.Source.NETWORK)

# ---- fixture path (no Api endpoints) --------------------------------------
func test_fetch_active_campaigns_from_fixture() -> void:
	var svc := CampaignService.new()   # bound to Api autoload (no campaign methods)
	var resp: CampaignDTO.ListResponse = await svc.fetch_active_campaigns()
	assert_not_null(resp)
	assert_true(svc.last_was_fixture(), "served from the bundled fixture, honestly labelled")
	assert_eq(resp.campaigns.size(), 3, "three fixture campaigns")
	assert_eq(resp.featured().size(), 1, "one featured")
	assert_eq(resp.free_unlock().size(), 2, "two with a free-unlock window")
	# Each card inherited the response server_time for its countdown.
	assert_eq(resp.campaigns[0].server_time, "2026-01-15T12:00:00Z")
	assert_true(resp.campaigns[0].time_remaining_ms_now() > 0, "fixture campaign is live at its server_time")

func test_fetch_campaign_detail_from_fixture() -> void:
	var svc := CampaignService.new()
	var c: CampaignDTO.Campaign = await svc.fetch_campaign("cmp_1111")
	assert_not_null(c)
	assert_eq(c.id, "cmp_1111")
	assert_eq(c.tracklist.size(), 3, "three tracks")
	assert_eq(c.goals.size(), 2, "two goals")
	assert_true(c.tracklist[0].free_unlock, "first track is free-unlock in the fixture")
	# The per-song override on track 0 resolves ahead of the campaign default.
	var cfg := CampaignDTO.resolve_visualizer(c, c.track_at(0))
	assert_eq(cfg.get("mode"), "tunnel", "track override wins over campaign nebula default")

func test_fetch_campaign_leaderboard_from_fixture() -> void:
	var svc := CampaignService.new()
	var page: LeaderboardDTO.Page = await svc.fetch_campaign_leaderboard("cmp_1111", "hard")
	assert_not_null(page)
	assert_eq(page.entries.size(), 3)
	assert_eq(page.entries[0].rank, 1)
	assert_eq(page.entries[0].grade, "S")

func test_blank_id_fails_cleanly() -> void:
	var svc := CampaignService.new()
	var c = await svc.fetch_campaign("")
	assert_null(c, "blank id → null, not a crash")
	assert_eq(svc.last_code(), "unprocessable")

# ---- Api path (stub exposes the endpoints) --------------------------------
func test_uses_api_when_endpoints_exist() -> void:
	var fake := FakeApi.new()
	var svc := CampaignService.new(fake)
	var resp: CampaignDTO.ListResponse = await svc.fetch_active_campaigns()
	assert_false(svc.last_was_fixture(), "used the Api endpoint, not the fixture")
	assert_eq(svc.last_source(), ApiResult.Source.NETWORK)
	assert_eq(resp.campaigns.size(), 1)
	assert_eq(resp.campaigns[0].id, "net_1")
	# The query carried the active-status filter.
	assert_eq(fake.calls[0][0], "list")
	assert_eq(fake.calls[0][1].get("status"), "active")

	var c: CampaignDTO.Campaign = await svc.fetch_campaign("net_x")
	assert_not_null(c)
	assert_eq(c.id, "net_x")
	assert_eq(fake.calls[1][0], "detail")

	var page: LeaderboardDTO.Page = await svc.fetch_campaign_leaderboard("net_x", "hard")
	assert_not_null(page)
	assert_eq(fake.calls[2][0], "lb")
	assert_eq(fake.calls[2][2].get("difficulty"), "hard", "valid difficulty forwarded")
	fake.free()
