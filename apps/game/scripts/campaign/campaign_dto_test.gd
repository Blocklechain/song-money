# campaign_dto_test.gd — the Phase-6 campaign mirror + its status/time-remaining
# derivation (SPEC §11/§23). Pins that the mirror reads server fields correctly
# and — critically — that status/countdown are derived from the SERVER reference
# time only (never the device clock), so a wrong device clock can never make an
# expired campaign look live.
extends TestBase

# Fixed server reference used across the derivation tests.
const SERVER_NOW := "2026-01-15T12:00:00Z"
const STARTS := "2026-01-10T00:00:00Z"
const ENDS := "2026-01-20T00:00:00Z"

func _summary(overrides: Dictionary = {}) -> CampaignDTO.Summary:
	var d := {
		"id": "cmp_1",
		"artist": {"artist_id": "a1", "display_name": "Artist One"},
		"title": "Test Campaign",
		"status": "active",
		"featured": true,
		"starts_at": STARTS,
		"ends_at": ENDS,
		"track_count": 3,
		"free_unlock_count": 1,
		"server_time": SERVER_NOW,
		"visualizer": {"mode": "nebula", "intensity": "standard"},
	}
	for k in overrides:
		d[k] = overrides[k]
	return CampaignDTO.Summary.from_dict(d)

# ---- iso parsing (pure string→int, not a clock read) ----------------------
func test_iso_to_unix_handles_zulu_and_offsets() -> void:
	var base := CampaignDTO.iso_to_unix("2026-01-15T12:00:00")
	assert_true(base > 0, "parses naive ISO")
	assert_eq(CampaignDTO.iso_to_unix("2026-01-15T12:00:00Z"), base, "trailing Z ignored")
	assert_eq(CampaignDTO.iso_to_unix("2026-01-15T12:00:00.123Z"), base, "fractional seconds dropped")
	assert_eq(CampaignDTO.iso_to_unix("2026-01-15T12:00:00+00:00"), base, "+00:00 offset dropped")
	assert_eq(CampaignDTO.iso_to_unix(""), 0, "empty → 0")
	assert_eq(CampaignDTO.iso_to_unix("not-a-date"), 0, "garbage → 0")

# ---- summary mirror -------------------------------------------------------
func test_summary_parses_server_fields() -> void:
	var c := _summary()
	assert_eq(c.id, "cmp_1")
	assert_eq(c.artist.display_name, "Artist One")
	assert_eq(c.status_label(), "active")
	assert_true(c.featured)
	assert_eq(c.track_count, 3)
	assert_eq(c.free_unlock_count, 1)
	assert_true(c.is_active())
	assert_false(c.is_read_only())

func test_unknown_status_degrades_to_draft() -> void:
	var c := _summary({"status": "bogus"})
	assert_eq(c.status_label(), "draft")

# ---- status / time-remaining derivation (SERVER time only) ----------------
func test_time_remaining_from_server_reference() -> void:
	var c := _summary()
	var expected := (c.ends_unix() - c.server_now_unix()) * 1000
	assert_true(expected > 0, "end is after the server reference")
	assert_eq(c.time_remaining_ms_now(), expected, "countdown measured from server_time, not device clock")
	# Jan 15 12:00Z → Jan 20 00:00Z is 4 days 12 hours.
	assert_eq(c.time_remaining_ms_now(), 388800 * 1000, "4d12h remaining")

func test_time_remaining_open_ended_is_sentinel() -> void:
	var c := _summary({"ends_at": ""})
	assert_eq(c.time_remaining_ms_now(), CampaignDTO.NO_TIME_REMAINING, "no end bound → NO_TIME_REMAINING")

func test_derive_status_active_in_window() -> void:
	var c := _summary()
	assert_eq(c.live_status(), "active", "server_time inside [starts,ends] → active")

func test_derive_status_scheduled_before_start() -> void:
	var c := _summary({"status": "scheduled", "server_time": "2026-01-01T00:00:00Z"})
	assert_eq(c.live_status(), "scheduled", "before starts_at → scheduled")
	# time-remaining still points at the end bound.
	assert_true(c.time_remaining_ms_now() > 0)

func test_derive_status_expired_after_end() -> void:
	var c := _summary({"status": "active", "server_time": "2026-02-01T00:00:00Z"})
	assert_eq(c.live_status(), "expired", "after ends_at → expired even if server status lagged")
	assert_eq(c.time_remaining_ms_now(), 0, "past the end → clamped to 0")

func test_draft_is_never_time_derived() -> void:
	var c := _summary({"status": "draft"})
	assert_eq(c.live_status(), "draft", "draft is a manual state, not time-derived")

# ---- list response + home-row split --------------------------------------
func test_list_response_stamps_server_time_and_splits_rows() -> void:
	var resp := CampaignDTO.ListResponse.from_dict({
		"server_time": SERVER_NOW,
		"campaigns": [
			{"id": "f1", "title": "Feat", "featured": true, "free_unlock_count": 0, "status": "active", "ends_at": ENDS},
			{"id": "u1", "title": "Free", "featured": false, "free_unlock_count": 2, "status": "active", "ends_at": ENDS},
			{"id": "n1", "title": "Neither", "featured": false, "free_unlock_count": 0, "status": "active", "ends_at": ENDS},
		],
	})
	assert_eq(resp.campaigns.size(), 3)
	# server_time is stamped onto each card so its countdown uses the server clock.
	assert_eq(resp.campaigns[0].server_time, SERVER_NOW, "card inherits response server_time")
	assert_true(resp.campaigns[0].time_remaining_ms_now() > 0, "card countdown works off stamped server_time")
	var feat := resp.featured()
	assert_eq(feat.size(), 1)
	assert_eq(feat[0].id, "f1")
	var free := resp.free_unlock()
	assert_eq(free.size(), 1)
	assert_eq(free[0].id, "u1")

# ---- detail mirror --------------------------------------------------------
func test_detail_parses_tracklist_sorted_and_goals() -> void:
	var c := CampaignDTO.Campaign.from_detail({
		"id": "cmp_1", "title": "EP", "status": "active", "server_time": SERVER_NOW,
		"description": "desc",
		"goals": [
			{"id": "g1", "kind": "full_combo", "reward_badge": "b1"},
			{"id": "g2", "kind": "complete_all"},
		],
		"tracklist": [
			{"position": 2, "song": {"song_id": "s3", "title": "Three"}},
			{"position": 0, "free_unlock": true, "song": {"song_id": "s1", "title": "One"}},
			{"position": 1, "song": {"song_id": "s2", "title": "Two"}},
		],
	})
	assert_eq(c.description, "desc")
	assert_eq(c.goals.size(), 2)
	assert_eq(c.goals[0].kind, "full_combo")
	assert_eq(c.goals[0].reward_badge, "b1")
	# tracklist sorted by position.
	assert_eq(c.tracklist.size(), 3)
	assert_eq(c.tracklist[0].song_id(), "s1")
	assert_eq(c.tracklist[1].song_id(), "s2")
	assert_eq(c.tracklist[2].song_id(), "s3")
	assert_true(c.tracklist[0].free_unlock)
	# track_count defaults to the tracklist size when the server omits it.
	assert_eq(c.track_count, 3)
	# lookups.
	assert_eq(c.track_at(1).song_id(), "s2")
	assert_not_null(c.track_for_song("s3"))
	assert_null(c.track_for_song("nope"))

func test_track_parses_inline_song_when_not_nested() -> void:
	# Tolerate a flat shape (card fields inline, no "song" wrapper).
	var t := CampaignDTO.Track.from_dict({"position": 0, "song_id": "flat", "title": "Flat"})
	assert_eq(t.song_id(), "flat")

# ---- per-song visualizer override resolution (SPEC §7/§11) ----------------
func test_resolve_visualizer_prefers_track_override() -> void:
	var campaign := CampaignDTO.Campaign.from_detail({
		"id": "c", "visualizer": {"mode": "nebula", "intensity": "standard"},
		"tracklist": [
			{"position": 0, "visualizer_override": {"mode": "tunnel", "intensity": "intense"}, "song": {"song_id": "s1"}},
			{"position": 1, "song": {"song_id": "s2"}},
		],
	})
	# Track 0 has its own override → it wins.
	var v0 := CampaignDTO.resolve_visualizer(campaign, campaign.track_at(0))
	assert_eq(v0.get("mode"), "tunnel", "per-song override wins")
	assert_eq(v0.get("intensity"), "intense")
	# Track 1 has none → inherits the campaign default.
	var v1 := CampaignDTO.resolve_visualizer(campaign, campaign.track_at(1))
	assert_eq(v1.get("mode"), "nebula", "falls back to campaign default")

func test_resolve_visualizer_empty_when_no_override_or_default() -> void:
	var campaign := CampaignDTO.Campaign.from_detail({
		"id": "c",
		"tracklist": [{"position": 0, "song": {"song_id": "s1"}}],
	})
	var v := CampaignDTO.resolve_visualizer(campaign, campaign.track_at(0))
	assert_true(v.is_empty(), "no override + no campaign default → {} (song/brand default downstream)")

func test_resolve_visualizer_shape_feeds_visualizer_host() -> void:
	# The resolved dict must be the {mode,intensity,palette} shape the Phase-5
	# VisualizerHost consumes (VisualizerRuntimeConfig.from_song), so a campaign
	# override flows through the existing host path unchanged.
	var campaign := CampaignDTO.Campaign.from_detail({
		"id": "c",
		"tracklist": [{
			"position": 0,
			"visualizer_override": {"mode": "radial", "intensity": "subtle", "palette": {"primary": "00ff00"}},
			"song": {"song_id": "s1"},
		}],
	})
	var cfg := CampaignDTO.resolve_visualizer(campaign, campaign.track_at(0))
	var rc := VisualizerRuntimeConfig.from_song(cfg, VisualizerSettings.new())
	assert_eq(rc.mode, "radial", "mode flows into VisualizerRuntimeConfig")
	assert_eq(rc.palette.primary, Color("00ff00"), "palette flows into VisualizerRuntimeConfig")
