# chart_clip_test.gd — Chart.clipped(): the 60s "play-song" clip used for Play
# Music + card replays (vs the full-track Emblade's Challenge).
extends TestBase

func _chart(duration_ms: int, note_times: Array) -> Chart:
	var c := Chart.new()
	c.chart_id = "c"
	c.song_id = "emblade_x"
	c.difficulty = Difficulty.MEDIUM
	c.algorithm_version = "auto-1.1.0"
	c.chart_version = 1
	c.audio_duration_ms = duration_ms
	c.offset_ms = 0
	c.max_score = 1000000
	var notes: Array[ChartNote] = []
	for i in note_times.size():
		var n := ChartNote.new()
		n.t_ms = int(note_times[i])
		n.lane = i % 4
		notes.append(n)
	c.notes = notes
	c.note_count = notes.size()
	return c

func test_clips_notes_and_duration() -> void:
	var full := _chart(180000, [0, 30000, 59999, 60000, 120000, 179000])
	var clip := full.clipped(60000)
	assert_eq(clip.audio_duration_ms, 60000, "duration capped to the clip length")
	# Notes strictly before 60000 survive (0, 30000, 59999); the 60000 one does not.
	assert_eq(clip.note_count, 3, "only notes before the clip point remain")
	assert_eq(clip.notes.size(), 3)
	for n in clip.notes:
		assert_true(n.t_ms < 60000, "no note at/after the clip point")

func test_preserves_identity_and_score() -> void:
	var full := _chart(180000, [0, 30000, 90000])
	var clip := full.clipped(60000)
	assert_eq(clip.song_id, "emblade_x", "same song")
	assert_eq(clip.difficulty, Difficulty.MEDIUM)
	assert_eq(clip.max_score, 1000000, "fixed max_score preserved")
	# Original is untouched (clipped returns a new Chart).
	assert_eq(full.note_count, 3, "source chart unchanged")
	assert_eq(full.audio_duration_ms, 180000)

func test_noop_when_clip_not_shorter() -> void:
	var full := _chart(60000, [0, 30000, 55000])
	assert_eq(full.clipped(60000), full, "clip == duration → unchanged self")
	assert_eq(full.clipped(90000), full, "clip longer than track → unchanged self")
	assert_eq(full.clipped(0), full, "non-positive clip → unchanged self")
	assert_eq(full.clipped(-5), full, "negative clip → unchanged self")
