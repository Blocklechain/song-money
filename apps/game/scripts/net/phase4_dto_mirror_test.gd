# phase4_dto_mirror_test.gd — verifies the Phase-4 Godot DTO mirrors
# (SessionDTO / ScoreDTO / LeaderboardDTO) deserialise the contract shapes
# (bundled fixtures + crafted dicts) into typed objects with the right values
# (SPEC §23). Pure parsing — no network.
extends TestBase

func _load(name: String) -> Dictionary:
	var path := "%s/%s.json" % [ApiConfig.FIXTURES_DIR, name]
	assert_true(FileAccess.file_exists(path), "fixture exists: %s" % path)
	var f := FileAccess.open(path, FileAccess.READ)
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed if parsed is Dictionary else {}

# --- SessionDTO -------------------------------------------------------------
func test_ranked_session_mirror() -> void:
	var s := SessionDTO.RankedSession.from_dict({
		"session_id": "ssssssss-0001-4sss-8sss-ssssssssssss",
		"user_id": "aaaaaaaa-0002-4aaa-8aaa-aaaaaaaaaaaa",
		"song_id": "11111111-1111-4111-8111-111111111111",
		"chart_id": "c1111111-0003-4111-8111-111111111111",
		"difficulty": "hard",
		"chart_version": 1,
		"chart_content_hash": "aaaa1111bbbb2222cccc3333dddd4444eeee5555ffff6666aaaa7777bbbb8888",
		"note_count": 540,
		"max_score": 1000000,
		"ranked": true,
		"status": "open",
		"started_at": "2026-12-26T00:00:00.000Z",
		"server_time": "2026-12-26T00:00:00.000Z",
	})
	assert_eq(s.difficulty, "hard")
	assert_eq(s.note_count, 540)
	assert_eq(s.max_score, 1000000)
	assert_true(s.is_open(), "status open")
	assert_eq(s.chart_content_hash.length(), 64, "sha-256 hex")

func test_ranked_session_matches_chart() -> void:
	var s := SessionDTO.RankedSession.new()
	s.chart_content_hash = "deadbeef" .repeat(8)
	s.note_count = 120
	var chart := Chart.new()
	chart.content_hash = "deadbeef" .repeat(8)
	chart.note_count = 120
	assert_true(s.matches_chart(chart), "same hash + note count matches")
	chart.note_count = 121
	assert_false(s.matches_chart(chart), "note-count divergence fails the integrity guard")
	chart.note_count = 120
	chart.content_hash = "cafebabe" .repeat(8)
	assert_false(s.matches_chart(chart), "content-hash divergence fails the integrity guard")

func test_start_request_to_dict() -> void:
	var body := SessionDTO.StartRequest.make("11111111-1111-4111-8111-111111111111", "medium", 2).to_dict()
	assert_eq(body["song_id"], "11111111-1111-4111-8111-111111111111")
	assert_eq(body["difficulty"], "medium")
	assert_eq(body["chart_version"], 2)

# --- ScoreDTO ---------------------------------------------------------------
func test_input_event_roundtrip() -> void:
	var e := ScoreDTO.TapEvent.make(3, -12)
	var d := e.to_dict()
	assert_eq(d["lane"], 3)
	assert_eq(d["t_ms"], -12, "a tap just before the first beat may be negative")
	var back := ScoreDTO.TapEvent.from_dict(d)
	assert_eq(back.lane, 3)
	assert_eq(back.t_ms, -12)

func test_client_reported_from_gameflow_summary() -> void:
	# GameFlow.last_results keys the tallies under "counts".
	var cr := ScoreDTO.ClientReportedScore.from_summary({
		"score": 942310, "accuracy": 0.961, "max_combo": 418, "grade": "S",
		"full_combo": false, "perfect_play": false,
		"counts": {"perfect": 300, "great": 100, "good": 18, "miss": 0},
	})
	assert_eq(cr.score, 942310)
	assert_almost_eq(cr.accuracy, 0.961)
	assert_eq(cr.grade, "S")
	assert_eq(cr.judgment_counts.perfect, 300)
	assert_eq(cr.judgment_counts.miss, 0)
	var body := cr.to_dict()
	assert_eq(body["judgment_counts"]["great"], 100)

func test_submission_result_mirror() -> void:
	var r := ScoreDTO.SubmissionResult.from_dict({
		"submission_id": "bbbbbbbb-0001-4bbb-8bbb-bbbbbbbbbbbb",
		"session_id": "ssssssss-0001-4sss-8sss-ssssssssssss",
		"outcome": "accepted",
		"score": 998500, "accuracy": 0.9985, "grade": "S", "max_combo": 540,
		"full_combo": true, "perfect_play": false,
		"judgment_counts": {"perfect": 520, "great": 20, "good": 0, "miss": 0},
		"rank": 1, "personal_best": true, "suspicious_reasons": [],
		"created_at": "2026-12-26T00:00:00.000Z",
	})
	assert_true(r.is_accepted(), "clean play accepted")
	assert_false(r.is_flagged())
	assert_true(r.has_rank)
	assert_eq(r.rank, 1)
	assert_true(r.personal_best)
	assert_eq(r.suspicious_reasons.size(), 0)

func test_submission_result_flagged_hides_rank() -> void:
	var r := ScoreDTO.SubmissionResult.from_dict({
		"submission_id": "bbbbbbbb-0002-4bbb-8bbb-bbbbbbbbbbbb",
		"session_id": "ssssssss-0002-4sss-8sss-ssssssssssss",
		"outcome": "flagged",
		"score": 1000000, "accuracy": 1.0, "grade": "S", "max_combo": 999,
		"full_combo": true, "perfect_play": true,
		"judgment_counts": {"perfect": 999, "great": 0, "good": 0, "miss": 0},
		"rank": null, "personal_best": false,
		"suspicious_reasons": ["superhuman_tap_rate", "score_mismatch"],
		"created_at": "2026-12-26T00:00:00.000Z",
	})
	assert_true(r.is_flagged(), "flagged play")
	assert_false(r.has_rank, "flagged → no rank present (null)")
	assert_eq(r.suspicious_reasons.size(), 2)
	assert_true(r.suspicious_reasons.has("superhuman_tap_rate"))

func test_shareable_result_mirror() -> void:
	var share := ScoreDTO.ShareableResult.from_dict(_load("shareable_result"))
	assert_eq(share.song_title, "Neon Pulse")
	assert_eq(share.artist_name, "VIOLET WAVE")
	assert_eq(share.grade, "S")
	assert_eq(share.rank, 1)
	assert_true(share.has_rank)
	assert_eq(share.share_path, "/r/bbbbbbbb-0001-4bbb-8bbb-bbbbbbbbbbbb")

# --- LeaderboardDTO ---------------------------------------------------------
func test_leaderboard_page_mirror() -> void:
	var page := LeaderboardDTO.Page.from_dict(_load("leaderboard_global"))
	assert_eq(page.scope, "global")
	assert_eq(page.song_id, "", "global scope: song_id null → empty")
	assert_eq(page.entries.size(), 3, "three ranked rows")
	assert_false(page.has_chart_version, "global scope: chart_version null")
	assert_false(page.has_more(), "no next cursor")
	assert_eq(page.total, 3)
	var top = page.entries[0]
	assert_eq(top.rank, 1)
	assert_eq(top.handle, "violet_wave")
	assert_eq(top.score, 998500)
	assert_almost_eq(top.accuracy, 0.9985)
	assert_true(top.full_combo)
	assert_eq(top.song_title, "Neon Pulse", "global rows name their song")

func test_player_profile_mirror() -> void:
	var p := LeaderboardDTO.PlayerProfile.from_dict(_load("player_profile"))
	assert_eq(p.handle, "dev_player")
	assert_eq(p.stats.rank_tier, "tempo")
	assert_true(LeaderboardDTO.RANK_TIERS.has(p.stats.rank_tier), "rank tier is a known tier")
	assert_eq(p.stats.level, 14)
	assert_eq(p.stats.full_combos, 9)
	assert_true(p.stats.has_avg_accuracy)
	assert_almost_eq(p.stats.avg_accuracy, 0.912)
	assert_eq(p.best_entries.size(), 2, "two best-chart entries")
	assert_eq(p.best_entries[0].song_title, "Midnight Drive")
	assert_eq(p.best_entries[0].rank, 2)

func test_leaderboard_entry_null_song_fields() -> void:
	# Difficulty-scope rows omit song_* (contract defaults them null).
	var e := LeaderboardDTO.Entry.from_dict({
		"rank": 1, "user_id": "aaaaaaaa-0001-4aaa-8aaa-aaaaaaaaaaaa", "handle": "x",
		"score": 500000, "accuracy": 0.8, "grade": "B", "max_combo": 10,
		"full_combo": false, "perfect_play": false, "achieved_at": "2026-12-26T00:00:00.000Z",
		"song_id": null, "song_title": null, "difficulty": null,
	})
	assert_eq(e.song_id, "", "null song_id → empty")
	assert_eq(e.difficulty, "", "null difficulty → empty")
