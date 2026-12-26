# Tests for async PvP-lite: the pure comparator/formatters, the PvP models, and
# the offline backend PvP flow (post → list → ghost-race attempt, co-op meter).
extends TestBase

var _b: OfflineBackend

func before_each() -> void:
	_b = OfflineBackend.new()
	_b.reset()

# --- pure comparator --------------------------------------------------------

func test_beat_and_margin() -> void:
	assert_true(TourPvp.beat(900, 800))
	assert_true(TourPvp.beat(800, 800))   # tie counts as a win (>=)
	assert_false(TourPvp.beat(799, 800))
	assert_eq(TourPvp.margin(900, 800), 100)
	assert_eq(TourPvp.margin(700, 800), -100)

func test_coop_percent_and_complete() -> void:
	assert_almost_eq(TourPvp.coop_percent(50, 100), 0.5, 0.0001)
	assert_almost_eq(TourPvp.coop_percent(200, 100), 1.0, 0.0001) # clamps
	assert_false(TourPvp.coop_complete(99, 100))
	assert_true(TourPvp.coop_complete(100, 100))

func test_attempt_label() -> void:
	assert_eq(TourPvp.attempt_label({"won": true, "score": 1000000, "target": 900000}), "You win by 100,000!")
	assert_eq(TourPvp.attempt_label({"won": false, "score": 800000, "target": 900000}), "100,000 short — try again")

# --- models -----------------------------------------------------------------

func test_challenge_and_coop_models() -> void:
	var c := TourModels.Challenge.parse({"id": "x", "song_id": "s", "score": 820000, "grade": "A"})
	assert_eq(c.score, 820000)
	assert_eq(c.grade, "A")
	var e := TourModels.CoopEvent.parse({"id": "e", "name": "Fest", "target": 100, "progress": 25})
	assert_almost_eq(e.percent(), 0.25, 0.0001)

# --- offline flow -----------------------------------------------------------

func test_offline_post_then_list_challenge() -> void:
	var posted := _b.tour_post_challenge("sub-1")
	assert_true(posted.ok)
	var id := String(posted.data["id"])
	var listed := _b.tour_list_challenges()
	var ids := []
	for c in listed.data["challenges"]:
		ids.append(String(c["id"]))
	assert_true(ids.has(id), "posted challenge appears in the list")

func test_offline_attempt_returns_win_or_loss() -> void:
	# the seeded rival-1 has a fixed target; a deterministic pseudo-score decides
	var res := _b.tour_record_attempt("rival-1", "my-sub")
	assert_true(res.ok)
	assert_true(res.data.has("won"))
	assert_eq(int(res.data["won"]) if res.data["won"] is int else (1 if res.data["won"] else 0),
		1 if TourPvp.beat(int(res.data["score"]), int(res.data["target"])) else 0,
		"offline won flag matches the comparator")

func test_offline_attempt_unknown_challenge_fails() -> void:
	assert_false(_b.tour_record_attempt("nope", "s").ok)

func test_offline_coop_contribute_advances() -> void:
	var before := int(_b.tour_list_coop().data["events"][0]["progress"])
	var res := _b.tour_contribute_coop("neon_nights", "sub-1")
	assert_true(res.ok)
	assert_eq(int(res.data["progress"]), before + 5)
