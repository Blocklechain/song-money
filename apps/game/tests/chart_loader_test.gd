# chart_loader_test.gd — exercises ChartLoader against the shared Phase-1 chart
# fixture and the CHART_FORMAT.md validity rules (SPEC §6, §23: chart validity).
extends TestBase

const FIXTURE := "res://tests/fixtures/chart.sample.json"

func _valid_chart_dict() -> Dictionary:
	return {
		"chart_id": "11111111-1111-4111-8111-111111111111",
		"song_id": "22222222-2222-4222-8222-222222222222",
		"difficulty": "easy",
		"algorithm_version": "1.0.0",
		"chart_version": 1,
		"audio_duration_ms": 183000,
		"offset_ms": 120,
		"lanes": 4,
		"notes": [
			{"t_ms": 500, "lane": 0, "kind": "tap"},
			{"t_ms": 1000, "lane": 2, "kind": "tap"},
		],
		"max_score": 1000000,
		"note_count": 2,
		"content_hash": "8beef9dd131d4df10102e48ce3e83548db62cd7f011f5cd4bdaf2d4e2f44572b",
	}

func test_loads_valid_fixture_from_file() -> void:
	var res := ChartLoader.load_from_file(FIXTURE)
	assert_true(res["ok"], "fixture should load: %s" % res["error"])
	var chart: Chart = res["chart"]
	assert_not_null(chart)
	assert_eq(chart.note_count, 2)
	assert_eq(chart.notes.size(), 2)
	assert_eq(chart.lanes, 4)
	assert_eq(chart.difficulty, "easy")
	assert_eq(chart.notes[0].t_ms, 500)
	assert_eq(chart.notes[1].lane, 2)
	assert_eq(chart.audio_duration_ms, 183000)

func test_rejects_bad_lane() -> void:
	var d := _valid_chart_dict()
	d["notes"][1]["lane"] = 4  # out of 0..3
	var res := ChartLoader.from_dict(d)
	assert_false(res["ok"], "lane 4 must be rejected")

func test_rejects_note_count_mismatch() -> void:
	var d := _valid_chart_dict()
	d["note_count"] = 3
	var res := ChartLoader.from_dict(d)
	assert_false(res["ok"], "note_count mismatch must be rejected")

func test_rejects_unsorted_notes() -> void:
	var d := _valid_chart_dict()
	d["notes"] = [
		{"t_ms": 1000, "lane": 0, "kind": "tap"},
		{"t_ms": 500, "lane": 2, "kind": "tap"},
	]
	var res := ChartLoader.from_dict(d)
	assert_false(res["ok"], "out-of-order notes must be rejected")

func test_rejects_note_past_duration() -> void:
	var d := _valid_chart_dict()
	d["notes"][1]["t_ms"] = 200000  # > audio_duration_ms
	var res := ChartLoader.from_dict(d)
	assert_false(res["ok"], "note past audio duration must be rejected")

func test_rejects_duplicate_note() -> void:
	var d := _valid_chart_dict()
	d["notes"] = [
		{"t_ms": 500, "lane": 0, "kind": "tap"},
		{"t_ms": 500, "lane": 0, "kind": "tap"},
	]
	var res := ChartLoader.from_dict(d)
	assert_false(res["ok"], "duplicate (t_ms,lane) must be rejected")

func test_rejects_wrong_lane_count() -> void:
	var d := _valid_chart_dict()
	d["lanes"] = 5
	var res := ChartLoader.from_dict(d)
	assert_false(res["ok"], "lanes != 4 must be rejected")

func test_rejects_bad_content_hash() -> void:
	var d := _valid_chart_dict()
	d["content_hash"] = "NOTHEX"
	var res := ChartLoader.from_dict(d)
	assert_false(res["ok"], "non-hex content_hash must be rejected")

func test_rejects_invalid_difficulty() -> void:
	var d := _valid_chart_dict()
	d["difficulty"] = "expert"
	var res := ChartLoader.from_dict(d)
	assert_false(res["ok"], "unknown difficulty must be rejected")
