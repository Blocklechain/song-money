# moderation_ui_test.gd — the Phase-7 UGC-safety client controls (SPEC §15;
# Apple App-Store Guideline 1.2). Proves headlessly that:
#   * the report dialog maps its reason picker + optional note to the exact
#     CreateReportInput body (dialog → payload mapping);
#   * the block dialog maps to the right blocked user id;
#   * the Api report/block net methods are SERVER-authoritative — refused (never
#     faked) offline, and require auth;
#   * the report/block affordances are wired from the song-detail, campaign and
#     player-profile surfaces to the right {kind, target_id}.
#
# Everything runs OFFLINE/FIXTURE (SPEC §23): the dialogs/screens build off-tree
# (their `_ready` only fires in a live tree), so each test drives the public
# methods directly, exactly like the Phase-3/4/5 scene tests.
extends TestBase

const REPORT_SCENE := "res://scenes/moderation/report_dialog.tscn"
const BLOCK_SCENE := "res://scenes/moderation/block_confirm.tscn"
const SONG_DETAIL_SCENE := "res://scenes/catalog/song_detail.tscn"
const CAMPAIGN_SCENE := "res://scenes/campaign/campaign_page.tscn"
const PROFILE_SCENE := "res://scenes/leaderboard/player_profile.tscn"

const SONG_ID := "11111111-1111-4111-8111-111111111111"

func before_each() -> void:
	Api.set_offline(true)
	Api.offline_backend().reset()
	Api._clear_session()

func after_each() -> void:
	Api._clear_session()
	Api.set_offline(false)

# ---------------------------------------------------------------------------
# Api pure helper + net-method honesty (SPEC §15/§24)
# ---------------------------------------------------------------------------
func test_report_body_is_the_contract_shape() -> void:
	var b := Api.report_body("user", "u-1", "impersonation", "  someone faking me  ")
	assert_eq(b, {"kind": "user", "target_id": "u-1", "reason": "impersonation", "details": "someone faking me"},
		"report_body maps to CreateReportInput + trims the note")

func test_report_body_omits_blank_note() -> void:
	var b := Api.report_body("song", "s-1", "spam", "   ")
	assert_false(b.has("details"), "blank note omitted (details is optional in the contract)")
	assert_eq(b["reason"], "spam")

func test_report_contract_enums_match() -> void:
	assert_eq(Api.REPORT_KINDS, ["song", "campaign", "artist", "user"], "ReportKind mirror")
	assert_eq(Api.REPORT_REASONS, ["copyright", "inappropriate_content", "spam", "impersonation", "other"],
		"ReportReason mirror")

func test_report_requires_auth() -> void:
	var r: ApiResult = await Api.report_content("song", SONG_ID, "spam", "")
	assert_false(r.ok, "cannot report while signed out")
	assert_eq(r.code, "unauthorized")

func test_report_refused_offline_never_faked() -> void:
	await Api.sign_in("dev_player", "pw_123456")
	var r: ApiResult = await Api.report_content("song", SONG_ID, "spam", "x")
	assert_false(r.ok, "reporting is refused offline, never faked (SPEC §24)")
	assert_eq(r.code, "unprocessable")

func test_block_requires_auth_and_refused_offline() -> void:
	var out: ApiResult = await Api.block_user("u-1")
	assert_false(out.ok)
	assert_eq(out.code, "unauthorized")
	await Api.sign_in("dev_player", "pw_123456")
	var r: ApiResult = await Api.block_user("u-1")
	assert_false(r.ok, "blocking refused offline, never faked")
	assert_eq(r.code, "unprocessable")

# ---------------------------------------------------------------------------
# Report dialog — the dialog → payload mapping
# ---------------------------------------------------------------------------
func _report_dialog():
	var d = load(REPORT_SCENE).instantiate()
	d._ensure_built()
	return d

func test_report_dialog_lists_every_reason_in_order() -> void:
	var d = _report_dialog()
	assert_eq(d._reason_picker.get_item_count(), Api.REPORT_REASONS.size(), "one item per reason")
	for i in Api.REPORT_REASONS.size():
		d._reason_picker.selected = i
		assert_eq(d.selected_reason(), Api.REPORT_REASONS[i], "index maps to the contract reason string")
	d.free()

func test_report_dialog_payload_maps_selection_and_note() -> void:
	var d = _report_dialog()
	d.open({"kind": "song", "target_id": SONG_ID, "title": "Neon Pulse"})
	d._reason_picker.selected = Api.REPORT_REASONS.find("inappropriate_content")
	d._note_field.text = "  explicit cover art  "
	var p: Dictionary = d.payload()
	assert_eq(p["kind"], "song")
	assert_eq(p["target_id"], SONG_ID)
	assert_eq(p["reason"], "inappropriate_content")
	assert_eq(p["details"], "explicit cover art", "note trimmed into details")
	d.free()

func test_report_dialog_defaults_first_reason_and_omits_empty_note() -> void:
	var d = _report_dialog()
	d.open({"kind": "artist", "target_id": "a-1"})
	var p: Dictionary = d.payload()
	assert_eq(p["kind"], "artist")
	assert_eq(p["reason"], Api.REPORT_REASONS[0], "defaults to the first reason")
	assert_false(p.has("details"), "empty note omitted")
	d.free()

# ---------------------------------------------------------------------------
# Block dialog — the target-id mapping
# ---------------------------------------------------------------------------
func test_block_dialog_target_id_mapping() -> void:
	var d = load(BLOCK_SCENE).instantiate()
	d._ensure_built()
	d.open({"user_id": "u-9", "display_name": "@troll"})
	assert_eq(d.target_id(), "u-9", "block dialog targets the given user id")
	assert_true(d.can_confirm(), "a real target can be confirmed")
	d.free()

func test_block_dialog_needs_a_target() -> void:
	var d = load(BLOCK_SCENE).instantiate()
	d._ensure_built()
	d.open({"user_id": "", "display_name": ""})
	assert_false(d.can_confirm(), "no target → nothing to confirm")
	d.free()

# ---------------------------------------------------------------------------
# Entry points: song detail → report song / report artist
# ---------------------------------------------------------------------------
func test_song_detail_reports_song_and_artist() -> void:
	var sd = load(SONG_DETAIL_SCENE).instantiate()
	await sd.load_song(SONG_ID)

	sd.report_song()
	var d = sd.report_dialog()
	assert_true(d.visible, "report dialog opens from the overflow menu")
	var ps: Dictionary = d.payload()
	assert_eq(ps["kind"], "song")
	assert_eq(ps["target_id"], sd.detail().song_id, "targets the shown song")

	sd.report_artist()
	var pa: Dictionary = sd.report_dialog().payload()
	assert_eq(pa["kind"], "artist")
	assert_eq(pa["target_id"], sd.detail().artist.artist_id, "targets the song's artist")
	sd.free()

# ---------------------------------------------------------------------------
# Entry point: campaign page → report campaign
# ---------------------------------------------------------------------------
func test_campaign_page_reports_campaign() -> void:
	var page = load(CAMPAIGN_SCENE).instantiate()
	page.build()
	await page.load_campaign("cmp_test_1")
	page.report_campaign()
	var d = page.report_dialog()
	assert_true(d.visible, "report dialog opens from the campaign overflow menu")
	var p: Dictionary = d.payload()
	assert_eq(p["kind"], "campaign")
	assert_eq(p["target_id"], page.campaign().id, "targets the shown campaign")
	page.free()

# ---------------------------------------------------------------------------
# Entry point: player profile → report user + block user
# ---------------------------------------------------------------------------
func test_player_profile_reports_and_blocks_user() -> void:
	var screen = load(PROFILE_SCENE).instantiate()
	await screen.load_profile("dev_player")

	# Safety actions are visible for another user's profile.
	assert_true(screen._report_btn.visible, "report action shown on another user's profile")
	assert_true(screen._block_btn.visible, "block action shown on another user's profile")

	screen.report_user()
	var rp: Dictionary = screen.report_dialog().payload()
	assert_eq(rp["kind"], "user")
	assert_ne(rp["target_id"], "", "targets the profile's user id")

	screen.block_viewed_user()
	assert_eq(screen.block_dialog().target_id(), rp["target_id"], "block targets the same user id")
	screen.free()
