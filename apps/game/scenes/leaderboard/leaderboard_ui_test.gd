# leaderboard_ui_test.gd — the Phase-4 LEADERBOARD UI acceptance (SPEC §2A/§2C,
# §16, §21, §23 "leaderboard correctness / consistency"), driven in OFFLINE/FIXTURE
# mode (public leaderboard reads are fixture-served; ranked writes are never
# fabricated offline).
#
# Covers:
#   * the leaderboard screen builds + binds the fixture global board into ranking
#     rows, honestly labelled as sample/offline data;
#   * scope rules — song/difficulty scopes without a song_id render a "pick a song"
#     prompt rather than an incomplete query (SPEC §16);
#   * a paged board appends a second page by cursor (SPEC §20);
#   * tapping a row routes to that player's profile (nav handoff);
#   * the player-profile screen builds + binds the fixture profile (stats + bests);
#   * the RESULTS placement card renders the SERVER rank from a shareable result
#     and from an accepted submission, is honest about a flagged/under-review one,
#     and produces a shareable public URL + text (SPEC §2C) — never a client rank.
extends TestBase

const LEADERBOARD := "res://scenes/leaderboard/leaderboard.tscn"
const PROFILE := "res://scenes/leaderboard/player_profile.tscn"

const NEON := "11111111-1111-4111-8111-111111111111"
const SUBMISSION := "bbbbbbbb-0001-4bbb-8bbb-bbbbbbbbbbbb"

var _prior_state: int = GameFlow.State.BOOT
var _prior_scope: String = "global"
var _prior_song: String = ""
var _prior_handle: String = ""

func before_each() -> void:
	_prior_state = GameFlow.state
	_prior_scope = GameFlow.pending_leaderboard_scope
	_prior_song = GameFlow.pending_song_id
	_prior_handle = GameFlow.pending_profile_handle
	Api.set_offline(true)
	Api._clear_session()
	GameFlow.pending_leaderboard_scope = "global"
	GameFlow.pending_song_id = ""
	GameFlow.pending_profile_handle = ""

func after_each() -> void:
	Api.set_offline(false)
	GameFlow.pending_leaderboard_scope = _prior_scope
	GameFlow.pending_song_id = _prior_song
	GameFlow.pending_profile_handle = _prior_handle
	GameFlow.to_state(_prior_state)

# --- board builds + binds the fixture ranking ------------------------------
func test_leaderboard_binds_fixture_global_board() -> void:
	var lb = load(LEADERBOARD).instantiate()
	await lb.reload()
	assert_eq(lb.scope(), LeaderboardDTO.SCOPE_GLOBAL)
	assert_eq(lb.shown_count(), 3, "the three fixture rows rendered")
	assert_eq(lb.shown_handles()[0], "violet_wave", "server rank order preserved (rank 1 first)")
	assert_true(lb.is_fixture(), "offline board honestly labelled as sample data")
	# The rows are real tappable controls built by the screen.
	assert_true(lb._rows.get_child_count() >= 3, "a row node per entry")
	lb.free()

# --- scope rules (SPEC §16) ------------------------------------------------
func test_song_scope_without_song_prompts_for_a_song() -> void:
	var lb = load(LEADERBOARD).instantiate()
	lb.set_scope(LeaderboardDTO.SCOPE_SONG)
	await lb.reload()
	assert_eq(lb.shown_count(), 0, "no song id → no incomplete query is sent")
	assert_true(lb._status.visible, "a prompt is shown instead")
	# With a song id the board loads (offline fixture).
	lb.set_song(NEON)
	await lb.reload()
	assert_eq(lb.shown_count(), 3, "a song-scoped board renders once a song is chosen")
	lb.free()

func test_difficulty_scope_tracks_selection() -> void:
	var lb = load(LEADERBOARD).instantiate()
	lb.set_song(NEON)
	lb.set_scope(LeaderboardDTO.SCOPE_DIFFICULTY)
	lb.set_difficulty(Difficulty.HARD)
	await lb.reload()
	var opts: Dictionary = lb.current_opts()
	assert_eq(opts["scope"], LeaderboardDTO.SCOPE_DIFFICULTY)
	assert_eq(opts["difficulty"], Difficulty.HARD)
	assert_eq(opts["song_id"], NEON)
	lb.free()

# --- paging (SPEC §20) -----------------------------------------------------
func _entry(rank: int, handle: String, score: int):
	return {
		"rank": rank, "user_id": "u%d" % rank, "handle": handle, "score": score,
		"accuracy": 0.9, "grade": "A", "max_combo": 100,
	}

func test_paged_board_appends_by_cursor() -> void:
	var lb = load(LEADERBOARD).instantiate()
	lb._ensure_built()
	var page_a = LeaderboardDTO.Page.from_dict({
		"scope": "global",
		"entries": [_entry(1, "a", 100), _entry(2, "b", 90)],
		"next_cursor": "cursor-2",
	})
	lb.bind_page(page_a, true)
	assert_eq(lb.shown_count(), 2, "first page bound")
	assert_true(lb.has_more(), "a cursor means more pages")

	var page_b = LeaderboardDTO.Page.from_dict({
		"scope": "global",
		"entries": [_entry(3, "c", 80)],
		"next_cursor": null,
	})
	lb.bind_page(page_b, false)
	assert_eq(lb.shown_count(), 3, "second page appended, not replaced")
	assert_false(lb.has_more(), "no cursor → end of the list")
	lb.free()

# --- row → profile nav handoff ---------------------------------------------
func test_row_tap_routes_to_player_profile() -> void:
	var lb = load(LEADERBOARD).instantiate()
	await lb.reload()
	lb.open_profile("violet_wave")
	assert_eq(GameFlow.pending_profile_handle, "violet_wave", "handle handed to GameFlow")
	assert_eq(GameFlow.state, GameFlow.State.PLAYER_PROFILE, "routed to the profile screen")
	lb.free()

# --- player profile builds + binds fixture ---------------------------------
func test_player_profile_binds_fixture() -> void:
	var prof = load(PROFILE).instantiate()
	await prof.load_profile("dev_player")
	assert_eq(prof.handle(), "dev_player")
	assert_eq(prof.best_count(), 2, "two fixture best-entries rendered")
	assert_true(prof.is_fixture(), "offline profile honestly labelled")
	assert_true(prof._stats_grid.get_child_count() > 0, "stat cells rendered")
	prof.free()

# --- results placement: from a shareable result ----------------------------
func test_result_placement_renders_from_shareable_fixture() -> void:
	var card := ResultPlacementCard.new()
	var share = await card.load_for_submission(SUBMISSION)
	assert_not_null(share, "offline shareable served from fixture")
	assert_eq(card.rank_text(), "1st", "SERVER rank rendered (not a client claim)")
	assert_true(card.can_share(), "an accepted, visible result is shareable")
	var detail := card.detail_text()
	assert_true(detail.contains("Neon Pulse"), "names the song: %s" % detail)
	card.free()

# --- results placement: from an accepted submission ------------------------
func test_result_placement_from_accepted_submission() -> void:
	var card := ResultPlacementCard.new()
	var sub = ScoreDTO.SubmissionResult.from_dict({
		"submission_id": SUBMISSION, "outcome": ScoreDTO.OUTCOME_ACCEPTED,
		"score": 998500, "accuracy": 0.9985, "grade": "S",
		"rank": 2, "personal_best": true,
	})
	card.bind_submission(sub, NEON, "Neon Pulse", "violet_wave")
	assert_eq(card.rank_text(), "2nd", "server rank from the submission")
	assert_true(card.detail_text().contains("NEW PERSONAL BEST"), "personal best surfaced")
	card.free()

# --- results placement: honest about an unverified score (SPEC §16) --------
func test_result_placement_flagged_is_under_review_not_ranked() -> void:
	var card := ResultPlacementCard.new()
	var sub = ScoreDTO.SubmissionResult.from_dict({
		"submission_id": SUBMISSION, "outcome": ScoreDTO.OUTCOME_FLAGGED,
		"score": 999999, "suspicious_reasons": ["superhuman_tap_rate"],
	})
	card.bind_submission(sub, NEON, "Neon Pulse")
	assert_eq(card.rank_text(), "Under review", "a flagged score is never shown as a rank")
	assert_false(card.can_share(), "an unverified score is not shareable")
	card.free()

# --- share action: public URL + text (SPEC §2C) ----------------------------
func test_share_action_builds_public_url_and_text() -> void:
	var card := ResultPlacementCard.new()
	card.set_share_base("https://leaderboards.example")
	await card.load_for_submission(SUBMISSION)
	var payload := card.share()
	assert_eq(payload["url"], "https://leaderboards.example/r/%s" % SUBMISSION, "public share URL from share_path")
	assert_true(str(payload["text"]).contains("ranked #1"), "share text names the server rank")
	assert_true(str(payload["text"]).contains("Neon Pulse"), "share text names the song")
	card.free()

# --- pure share formatter --------------------------------------------------
func test_share_formatter_is_pure_and_honest() -> void:
	var share = ScoreDTO.ShareableResult.from_dict({
		"submission_id": SUBMISSION, "song_title": "Neon Pulse", "artist_name": "VIOLET WAVE",
		"difficulty": "hard", "score": 998500, "accuracy": 0.9985, "grade": "S",
		"rank": 1, "full_combo": true, "share_path": "/r/%s" % SUBMISSION,
	})
	assert_eq(ShareFormatter.share_url(share, "https://x.test"), "https://x.test/r/%s" % SUBMISSION)
	assert_eq(ShareFormatter.group_thousands(998500), "998,500")
	assert_eq(ShareFormatter.rank_label(1), "1st")
	assert_eq(ShareFormatter.rank_label(22), "22nd")
	assert_eq(ShareFormatter.accuracy_text(0.9985), "99.85%")
	var text := ShareFormatter.share_text(share)
	assert_true(text.contains("FULL COMBO"), "full-combo badge in the share text")

	# A result with no server rank never fabricates one.
	var unranked = ScoreDTO.ShareableResult.from_dict({
		"submission_id": SUBMISSION, "song_title": "Neon Pulse", "difficulty": "easy",
		"score": 1000, "grade": "C", "share_path": "/r/%s" % SUBMISSION,
	})
	assert_false(ShareFormatter.share_text(unranked).contains("ranked #"), "no rank claimed when the server gave none")
