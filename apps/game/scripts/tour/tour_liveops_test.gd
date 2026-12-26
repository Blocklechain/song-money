# Tests for TourLiveops — time-gated content selection (Phase H). Pure: `now` is
# injected, so these are deterministic.
extends TestBase

# A fixed clock: 2026-06-15T12:00:00Z, derived via the same parser the code uses
# so the test never drifts from the implementation's epoch handling.
var NOW: int = 0

func before_each() -> void:
	NOW = int(Time.get_unix_time_from_datetime_string("2026-06-15T12:00:00"))

func _ev(id: String, start: String, finish, active := true) -> Dictionary:
	return {"id": id, "starts_at": start, "ends_at": finish, "active": active}

func test_is_live_window() -> void:
	# started an hour ago, ends in an hour → live
	assert_true(TourLiveops.is_live(_ev("a", "2026-06-15T11:00:00Z", "2026-06-15T13:00:00Z"), NOW))
	# starts in the future → not live
	assert_false(TourLiveops.is_live(_ev("b", "2026-06-16T00:00:00Z", "2026-06-17T00:00:00Z"), NOW))
	# already ended → not live
	assert_false(TourLiveops.is_live(_ev("c", "2026-06-01T00:00:00Z", "2026-06-10T00:00:00Z"), NOW))

func test_inactive_flag_hides_event() -> void:
	assert_false(TourLiveops.is_live(_ev("x", "2026-06-15T11:00:00Z", "2026-06-15T13:00:00Z", false), NOW))

func test_evergreen_event_is_live() -> void:
	assert_true(TourLiveops.is_live({"id": "ever", "active": true}, NOW))
	assert_eq(TourLiveops.seconds_remaining({"id": "ever"}, NOW), -1)

func test_active_events_filters() -> void:
	var events := [
		_ev("live", "2026-06-15T11:00:00Z", "2026-06-15T13:00:00Z"),
		_ev("past", "2026-06-01T00:00:00Z", "2026-06-02T00:00:00Z"),
		_ev("future", "2026-07-01T00:00:00Z", "2026-07-02T00:00:00Z"),
	]
	var live := TourLiveops.active_events(events, NOW)
	assert_eq(live.size(), 1)
	assert_eq(String(live[0]["id"]), "live")

func test_seconds_remaining() -> void:
	assert_eq(TourLiveops.seconds_remaining(_ev("a", "2026-06-15T11:00:00Z", "2026-06-15T13:00:00Z"), NOW), 3600)

func test_featured_prefers_soonest_ending() -> void:
	var events := [
		_ev("ends_late", "2026-06-15T00:00:00Z", "2026-06-20T00:00:00Z"),
		_ev("ends_soon", "2026-06-15T00:00:00Z", "2026-06-15T18:00:00Z"),
		{"id": "evergreen", "active": true},
	]
	assert_eq(String(TourLiveops.featured(events, NOW)["id"]), "ends_soon")

func test_featured_empty_when_none_live() -> void:
	assert_true(TourLiveops.featured([_ev("past", "2026-06-01T00:00:00Z", "2026-06-02T00:00:00Z")], NOW).is_empty())

func test_featured_falls_back_to_evergreen() -> void:
	assert_eq(String(TourLiveops.featured([{"id": "evergreen", "active": true}], NOW)["id"]), "evergreen")
