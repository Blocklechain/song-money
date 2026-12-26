# NoteSpawner tests (SPEC §23 — gameplay timing tested separately from rendering).
#
# These drive the spawn schedule with SYNTHETIC song times (no Conductor, no
# nodes, no renderer) to prove, for a small known chart, that the right number of
# notes spawn on the right lanes at the right times — exactly the logic the
# Playfield relies on. No rendering is asserted. Spawn timing is derived purely
# from `t_ms` and the approach window, so a pass here means the real gameplay
# path (fed by `Conductor.song_time_ms()`) schedules correctly too.
extends TestBase

const APPROACH := NoteSpawner.BASE_APPROACH_MS # 1500.0 at note_speed 1.0

# Sorted ascending by t_ms (CHART_FORMAT.md rule 5). Per lane:
#   lane0: 2000, 3500        (2)
#   lane1: 2500, 6500        (2)
#   lane2: 2000, 5000        (2)
#   lane3: 3500              (1)
# total 7.
const CHART_JSON := """
{
  "chart_id": "11111111-1111-4111-8111-111111111111",
  "song_id": "22222222-2222-4222-8222-222222222222",
  "difficulty": "medium",
  "algorithm_version": "1.0.0",
  "chart_version": 1,
  "audio_duration_ms": 8000,
  "offset_ms": 0,
  "lanes": 4,
  "notes": [
    { "t_ms": 2000, "lane": 0, "kind": "tap" },
    { "t_ms": 2000, "lane": 2, "kind": "tap" },
    { "t_ms": 2500, "lane": 1, "kind": "tap" },
    { "t_ms": 3500, "lane": 3, "kind": "tap" },
    { "t_ms": 3500, "lane": 0, "kind": "tap" },
    { "t_ms": 5000, "lane": 2, "kind": "tap" },
    { "t_ms": 6500, "lane": 1, "kind": "tap" }
  ],
  "max_score": 1000000,
  "note_count": 7
}
"""

func _make_chart() -> Chart:
	var result := ChartLoader.parse(CHART_JSON)
	assert_true(result.ok, "fixture chart must load: %s" % result.error)
	return result.chart

# Steps a synthetic clock across the whole song and records (song_time, lane)
# for every spawn, asserting each note spawns exactly once at its spawn time.
func test_spawns_right_count_per_lane_at_right_times() -> void:
	var chart := _make_chart()
	var spawner := NoteSpawner.new()
	spawner.setup(chart, 1.0)

	var spawn_time_of: Dictionary = {}   # index -> observed song_time at spawn
	var per_lane := [0, 0, 0, 0]
	var total := 0

	var t := 0.0
	while t <= 5600.0: # past the last spawn time (6500 - 1500 = 5000)
		for index in spawner.poll_spawns(t):
			assert_false(spawn_time_of.has(index), "note %d spawned twice" % index)
			spawn_time_of[index] = t
			var note := spawner.note_at(index)
			per_lane[note.lane] += 1
			total += 1
		t += 10.0

	# Every note spawned exactly once.
	assert_eq(total, 7, "all notes spawn once")
	assert_eq(spawn_time_of.size(), 7, "all note indices seen")

	# Per-lane counts match the chart.
	assert_eq(per_lane[0], 2, "lane 0 count")
	assert_eq(per_lane[1], 2, "lane 1 count")
	assert_eq(per_lane[2], 2, "lane 2 count")
	assert_eq(per_lane[3], 1, "lane 3 count")

	# Each note appeared exactly at t_ms - approach, on a 10ms-aligned grid.
	for index in spawn_time_of:
		var expected := float(spawner.note_at(index).t_ms) - APPROACH
		assert_almost_eq(spawn_time_of[index], expected, 0.001,
			"note %d spawn time" % index)
		assert_almost_eq(spawner.spawn_time_ms(index), expected, 0.001,
			"note %d spawn_time_ms formula" % index)

func test_notes_do_not_spawn_before_their_spawn_time() -> void:
	var chart := _make_chart()
	var spawner := NoteSpawner.new()
	spawner.setup(chart, 1.0)
	# First spawn time is 2000 - 1500 = 500. Just before it, nothing spawns.
	assert_eq(spawner.poll_spawns(499.0).size(), 0, "nothing spawns before 500ms")
	# At 500ms the two t=2000 notes (lanes 0 and 2) spawn together (a chord).
	var at500 := spawner.poll_spawns(500.0)
	assert_eq(at500.size(), 2, "chord spawns two notes at 500ms")

func test_poll_returns_ascending_indices_once_each() -> void:
	var chart := _make_chart()
	var spawner := NoteSpawner.new()
	spawner.setup(chart, 1.0)
	# A single huge time flushes the whole backlog in order.
	var all_indices := spawner.poll_spawns(1.0e9)
	assert_eq(all_indices, [0, 1, 2, 3, 4, 5, 6], "all indices, ascending")
	# Monotonic: a second poll yields nothing.
	assert_eq(spawner.poll_spawns(1.0e9).size(), 0, "no re-spawn")
	assert_eq(spawner.pending_count(), 0, "nothing pending")

func test_progress_is_zero_at_spawn_one_at_judgment_line() -> void:
	var chart := _make_chart()
	var spawner := NoteSpawner.new()
	spawner.setup(chart, 1.0)
	# Note index 0: t_ms 2000, spawn 500.
	assert_almost_eq(spawner.progress_for(0, 500.0), 0.0, 0.0001, "progress at spawn")
	assert_almost_eq(spawner.progress_for(0, 2000.0), 1.0, 0.0001, "progress at line")
	assert_almost_eq(spawner.progress_for(0, 1250.0), 0.5, 0.0001, "progress at midpoint")
	assert_true(spawner.progress_for(0, 2750.0) > 1.0, "progress past line")

func test_note_speed_scales_approach_window_not_hit_time() -> void:
	var chart := _make_chart()
	var spawner := NoteSpawner.new()
	spawner.setup(chart, 1.0)
	assert_almost_eq(spawner.approach_ms(), 1500.0, 0.001, "default approach")

	spawner.set_note_speed(2.0) # faster -> shorter window
	assert_almost_eq(spawner.approach_ms(), 750.0, 0.001, "2x speed approach")
	# Hit time is unchanged; only the spawn time moves.
	assert_almost_eq(spawner.spawn_time_ms(0), 2000.0 - 750.0, 0.001, "spawn time at 2x")

	spawner.set_note_speed(0.5) # slower -> longer window
	assert_almost_eq(spawner.approach_ms(), 3000.0, 0.001, "half speed approach")

	# A zero/garbage speed is clamped so the window can never be infinite.
	spawner.set_note_speed(0.0)
	assert_almost_eq(spawner.approach_ms(), 1500.0 / NoteSpawner.MIN_NOTE_SPEED, 0.001,
		"zero speed clamped")

func test_reset_respawns_from_start() -> void:
	var chart := _make_chart()
	var spawner := NoteSpawner.new()
	spawner.setup(chart, 1.0)
	assert_eq(spawner.poll_spawns(1.0e9).size(), 7, "drained once")
	spawner.reset()
	assert_eq(spawner.poll_spawns(1.0e9).size(), 7, "re-spawns all after reset")

func test_resync_seek_skips_passed_notes_and_keeps_inflight() -> void:
	var chart := _make_chart()
	var spawner := NoteSpawner.new()
	spawner.setup(chart, 1.0)
	# Seek to 3000ms. Notes with t_ms < 3000 (indices 0,1,2) are passed and must
	# NOT re-spawn. In-flight notes at 3000 (spawn_time 2000 <= 3000, t_ms 3500)
	# are indices 3 and 4 — they spawn immediately on the next poll.
	spawner.resync(3000.0)
	var at_seek := spawner.poll_spawns(3000.0)
	assert_eq(at_seek, [3, 4], "in-flight notes spawn after seek")
	# The passed notes never appear again.
	assert_eq(spawner.poll_spawns(1.0e9), [5, 6], "only later notes remain")
