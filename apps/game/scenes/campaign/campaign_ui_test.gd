# campaign_ui_test.gd — acceptance for the FINISHED in-game campaign UI (SPEC §11,
# §23). Complements the foundation smoke test (campaign_scenes_test.gd): where that
# proves the seams compose + hand off, this proves the built UI renders the rich
# sections, derives time-remaining/status strictly from the SERVER reference time,
# resolves the per-song visualizer override into the gameplay handoff, and that the
# home discovery rows render server-flagged campaign cards. All reads are
# fixture-backed (CampaignService serves bundled fixtures while the Api campaign
# endpoints are pending), so the suite is deterministic + offline.
extends TestBase

const PAGE := "res://scenes/campaign/campaign_page.tscn"
const ROWS := "res://scenes/campaign/campaign_home_rows.tscn"

func after_each() -> void:
	# Leave the shared GameFlow autoload clean for later suites.
	CampaignNav.clear_pending_campaign_id(GameFlow)
	if GameFlow.has_meta("_campaign_view_registered"):
		GameFlow.remove_meta("_campaign_view_registered")
	GameFlow.pending_song_id = ""
	GameFlow.pending_difficulty = ""
	GameFlow.pending_visualizer = {}
	GameFlow.to_state(GameFlow.State.BOOT)

# ---- campaign page: rich section render -----------------------------------
func test_page_renders_rich_sections() -> void:
	var page = (load(PAGE) as PackedScene).instantiate()
	page.build()
	await page.load_campaign("cmp_1111")
	# Each section mount keeps its Header at child 0; content follows.
	# 3 fixture tracks → 3 track cards.
	assert_eq(page.tracklist.get_child_count(), 1 + 3, "a card per fixture track")
	# 2 fixture goals.
	assert_eq(page.goals.get_child_count(), 1 + 2, "a card per campaign goal")
	# 3 fixture leaderboard entries.
	assert_eq(page.leaderboard.get_child_count(), 1 + 3, "a row per ranked entry")
	# Play CTA for the first unlocked track (track 0 is unlocked in the fixture).
	assert_eq(page.play_mount.get_child_count(), 1 + 1, "a play CTA for the first playable track")
	page.free()

# ---- time-remaining + status display (SERVER time only, SPEC §11) ----------
func test_page_time_remaining_and_status_chip() -> void:
	var page = (load(PAGE) as PackedScene).instantiate()
	page.build()
	await page.load_campaign("cmp_1111")
	# Fixture: server_time 2026-01-15T12:00Z, ends 2026-01-20T00:00Z → "4d 12h left".
	assert_eq(page.time_remaining_text(), "4d 12h left", "countdown derived from SERVER time, not device clock")
	assert_true(page.status_chip.text.contains("LIVE"), "active campaign shows a LIVE chip: %s" % page.status_chip.text)
	page.free()

func test_campaign_format_status_and_time_labels() -> void:
	var now := "2026-01-15T12:00:00Z"
	# Scheduled (starts in the future).
	var scheduled := CampaignDTO.Summary.from_dict({
		"status": "scheduled", "starts_at": "2026-01-18T00:00:00Z",
		"ends_at": "2026-01-25T00:00:00Z", "server_time": now,
	})
	assert_eq(CampaignFormat.status_chip(scheduled), "SCHEDULED")
	assert_true(CampaignFormat.time_remaining_label(scheduled).begins_with("Starts in"), "scheduled shows a start countdown")
	# Expired (end is in the past per SERVER time) — never shown as live.
	var expired := CampaignDTO.Summary.from_dict({
		"status": "active", "ends_at": "2026-01-10T00:00:00Z", "server_time": now,
	})
	assert_eq(CampaignFormat.status_chip(expired), "ENDED", "a past end is ENDED regardless of the stored string")
	assert_eq(CampaignFormat.time_remaining_label(expired), "Ended")
	# Active, open-ended (no end bound) → ongoing.
	var ongoing := CampaignDTO.Summary.from_dict({
		"status": "active", "starts_at": "2026-01-10T00:00:00Z", "ends_at": "", "server_time": now,
	})
	assert_eq(CampaignFormat.status_chip(ongoing), "LIVE")
	assert_eq(CampaignFormat.time_remaining_label(ongoing), "Ongoing")
	# Pure duration formatter.
	assert_eq(CampaignFormat.duration_text(2 * 86400 * 1000 + 3 * 3600 * 1000), "2d 3h")
	assert_eq(CampaignFormat.duration_text(0), "0m")

# ---- per-song visualizer resolution (SPEC §7/§11) --------------------------
func test_page_resolves_per_song_visualizer() -> void:
	var page = (load(PAGE) as PackedScene).instantiate()
	page.build()
	await page.load_campaign("cmp_1111")
	var c = page.campaign()
	# Track 0 has a per-song override → wins over the campaign default.
	assert_eq(page.track_visualizer_mode(c.track_at(0)), "tunnel", "track override wins")
	assert_eq(page.track_visualizer_label(c.track_at(0)), "Tunnel")
	# Track 1 has no override → inherits the campaign default visualizer (nebula).
	assert_eq(page.track_visualizer_mode(c.track_at(1)), "nebula", "campaign default inherited")
	page.free()

func test_resolve_visualizer_falls_back_to_brand_default() -> void:
	# No campaign default + no per-song override → "" (gameplay uses brand default).
	var cmp := CampaignDTO.Campaign.from_detail({
		"id": "c", "visualizer": {},
		"tracklist": [{"position": 0, "visualizer_override": {}, "song": {"song_id": "s", "difficulties": ["easy"]}}],
	})
	assert_eq(CampaignDTO.resolve_visualizer(cmp, cmp.track_at(0)), {}, "empty → brand/song default downstream")

func test_play_track_feeds_resolved_visualizer_to_gameflow() -> void:
	var page = (load(PAGE) as PackedScene).instantiate()
	page.build()
	await page.load_campaign("cmp_1111")
	var c = page.campaign()
	var ok: bool = page.play_track(c.track_at(0), Difficulty.HARD)
	assert_true(ok, "play_track accepted")
	assert_eq(GameFlow.pending_song_id, "song_single", "song handoff set")
	assert_eq(GameFlow.pending_difficulty, Difficulty.HARD, "difficulty handoff set")
	assert_eq(GameFlow.pending_visualizer.get("mode"), "tunnel", "per-song override flows into the VisualizerHost path")
	assert_eq(GameFlow.state, GameFlow.State.PLAYING, "navigated to PLAYING")
	page.free()

# ---- home discovery rows: cards + handoff ---------------------------------
func test_home_rows_render_cards() -> void:
	var rows = (load(ROWS) as PackedScene).instantiate()
	rows.build()
	await rows.load_rows()
	# featured: 1 campaign in the fixture → one card inside the strip.
	assert_eq(_card_count(rows.featured_row), 1, "one featured card")
	# free-unlock: 2 campaigns offering a free-unlock window.
	assert_eq(_card_count(rows.free_unlock_row), 2, "two free-unlock cards")
	rows.free()

func test_home_card_opens_campaign_handoff() -> void:
	var rows = (load(ROWS) as PackedScene).instantiate()
	rows.build()
	await rows.load_rows()
	var seen := {"id": ""}
	rows.campaign_selected.connect(func(cid): seen["id"] = cid)
	var ok: bool = rows.open_campaign("cmp_1111")
	assert_true(ok, "open_campaign accepted")
	assert_eq(seen["id"], "cmp_1111", "card selection signal fired")
	assert_eq(CampaignNav.get_pending_campaign_id(GameFlow), "cmp_1111", "pending id carried via the handoff")
	assert_eq(GameFlow.state, CampaignNav.STATE_CAMPAIGN, "navigated to the reserved CAMPAIGN state")
	rows.free()

# Count the cards rendered inside a discovery row (Header at 0, then a Strip scroll
# whose single HBox child holds the cards).
func _card_count(row: VBoxContainer) -> int:
	if row == null or row.get_child_count() < 2:
		return 0
	var strip := row.get_child(1)
	if not (strip is ScrollContainer) or strip.get_child_count() == 0:
		return 0
	return strip.get_child(0).get_child_count()
