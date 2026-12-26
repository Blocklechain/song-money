# campaign_scenes_test.gd — headless composition + handoff smoke for the Phase-6
# campaign scene seams (SPEC §11/§23). Proves the campaign page + home-row scenes
# parse, compose their named MOUNT POINTS without a renderer, render a fixture-
# backed campaign, and that the CampaignNav handoff (nav reservation + pending_*
# + the per-song visualizer override) wires through to the existing GameFlow /
# VisualizerHost path. It does not assert finished UI (the game-campaign-ui build
# agent owns that); it proves the foundation composes + hands off.
extends TestBase

func after_each() -> void:
	# Leave the shared GameFlow autoload clean for later suites.
	CampaignNav.clear_pending_campaign_id(GameFlow)
	if GameFlow.has_meta("_campaign_view_registered"):
		GameFlow.remove_meta("_campaign_view_registered")
	GameFlow.pending_song_id = ""
	GameFlow.pending_difficulty = ""
	GameFlow.pending_visualizer = {}
	GameFlow.to_state(GameFlow.State.BOOT)

# ---- campaign page scene --------------------------------------------------
func test_campaign_page_composes_mount_points() -> void:
	var packed := load("res://scenes/campaign/campaign_page.tscn") as PackedScene
	assert_not_null(packed, "campaign_page.tscn loads")
	var page := packed.instantiate()
	assert_not_null(page, "instantiates")
	page.build()   # idempotent, tree-independent (SPEC §23)
	for mount_name in page.MOUNT_NAMES:
		assert_not_null(page.get_node_or_null("Root/%s" % mount_name), "mount point present: %s" % mount_name)
	page.free()

func test_campaign_page_renders_fixture_campaign() -> void:
	var page = (load("res://scenes/campaign/campaign_page.tscn") as PackedScene).instantiate()
	page.build()
	await page.load_campaign("cmp_1111")
	var c = page.campaign()
	assert_not_null(c, "fixture campaign loaded")
	assert_eq(page.title_label.text, "Neon Horizon EP", "title rendered into the mount")
	assert_eq(page.artist_name.text, "Aurora Fields", "artist rendered")
	# time-remaining text is derived from the fixture's SERVER time (not the device).
	assert_true(page.time_remaining_text().ends_with("left"), "live countdown label from server_time")
	assert_not_null(page.campaign_leaderboard(), "campaign leaderboard fetched")
	page.free()

# ---- home-row seam scene --------------------------------------------------
func test_home_rows_compose_and_split() -> void:
	var rows = (load("res://scenes/campaign/campaign_home_rows.tscn") as PackedScene).instantiate()
	rows.build()
	assert_not_null(rows.get_node_or_null("Root/FeaturedRow"), "featured row mount present")
	assert_not_null(rows.get_node_or_null("Root/FreeUnlockRow"), "free-unlock row mount present")
	await rows.load_rows()
	assert_eq(rows.featured().size(), 1, "one featured campaign in the fixture")
	assert_eq(rows.free_unlock().size(), 2, "two free-unlock campaigns")
	rows.free()

# ---- CampaignNav handoff --------------------------------------------------
func test_nav_open_campaign_sets_pending_and_navigates() -> void:
	var ok := CampaignNav.open_campaign(GameFlow, "cmp_777")
	assert_true(ok, "open_campaign accepted")
	assert_eq(CampaignNav.get_pending_campaign_id(GameFlow), "cmp_777", "pending id carried via the handoff")
	assert_eq(GameFlow.state, CampaignNav.STATE_CAMPAIGN, "navigated to the reserved CAMPAIGN state")
	# The view is registered on GameFlow's additive registry (no lead-file edit).
	assert_eq(GameFlow._view_for(CampaignNav.STATE_CAMPAIGN), CampaignNav.CAMPAIGN_SCENE)

func test_nav_open_campaign_rejects_blank() -> void:
	assert_false(CampaignNav.open_campaign(GameFlow, ""), "blank id rejected")

func test_play_track_resolves_visualizer_into_gameflow_handoff() -> void:
	var campaign := CampaignDTO.Campaign.from_detail({
		"id": "c",
		"visualizer": {"mode": "nebula", "intensity": "standard"},
		"tracklist": [{
			"position": 0,
			"visualizer_override": {"mode": "radial", "intensity": "subtle", "palette": {"primary": "00ff00"}},
			"song": {"song_id": "song_x", "difficulties": ["easy", "hard"]},
		}],
	})
	var ok := CampaignNav.play_track(GameFlow, campaign, campaign.track_at(0), Difficulty.HARD)
	assert_true(ok, "play_track accepted")
	assert_eq(GameFlow.pending_song_id, "song_x", "song handoff set (existing GameFlow var)")
	assert_eq(GameFlow.pending_difficulty, Difficulty.HARD, "difficulty handoff set")
	# The per-song override flowed into the EXISTING pending_visualizer path that
	# game.gd feeds to VisualizerHost (Phase 5) — no game.gd change needed.
	assert_eq(GameFlow.pending_visualizer.get("mode"), "radial", "per-song override → pending_visualizer")
	assert_eq(GameFlow.state, GameFlow.State.PLAYING, "navigated to PLAYING")
