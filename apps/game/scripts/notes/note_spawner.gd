# NoteSpawner — the pure, renderer-free spawn/approach schedule for a chart
# (SPEC §4 gameplay, §5 sync, §23 testable-without-rendering).
#
# This is the LOGIC heart of the note subsystem. It answers two questions for a
# given song time, with NO dependency on nodes, the scene tree, or a renderer so
# it is unit-testable headlessly (SPEC §23):
#
#   1. which notes should newly ENTER the playfield (begin their approach) now?
#   2. how far along its approach (0 .. 1) is a given note at a given song time?
#
# It is deliberately NOT a Node and never reads the clock itself. The Playfield
# scene feeds it `song_time_ms` sourced from the authoritative `Conductor`
# (SPEC §5) — the spawner only does arithmetic on the time it is handed, so the
# same code path a test drives with synthetic times is the one gameplay uses.
#
# Approach model
# --------------
# A note travels a fixed on-screen distance from the spawn edge to the judgment
# line over `approach_ms`. It is at the judgment line exactly when
# `song_time_ms == note.t_ms`, so it must become visible `approach_ms` earlier:
#
#     spawn_time_ms(note) = note.t_ms - approach_ms
#     progress(note, t)   = (t - spawn_time_ms(note)) / approach_ms
#                           = 1.0 - (note.t_ms - t) / approach_ms
#
# progress 0.0 = just spawned at the top edge, 1.0 = on the judgment line,
# > 1.0 = past the line (a late / missed note sliding away). The spawner never
# clamps progress; the renderer decides how far past the line to draw and when
# to recycle the node.
#
# `note_speed` (GameConfig / CalibrationStore, SPEC §5) is a cosmetic scroll
# multiplier: a higher speed means notes cover the fixed distance faster, i.e. a
# SHORTER approach window. It never changes a note's `t_ms` and so never affects
# judgment or score — only how early a note appears and how fast it moves.
#
# Spawning is a monotonic forward scan over `chart.notes`, which ChartLoader
# guarantees sorted ascending by `t_ms` (CHART_FORMAT.md rule 5); `approach_ms`
# is constant, so spawn times are sorted too and a single advancing cursor is
# correct and allocation-free. `reset()` (restart) and `resync()` (seek) move
# the cursor so the schedule stays correct across transport changes (SPEC §5).
class_name NoteSpawner
extends RefCounted

# On-screen travel time from the spawn edge to the judgment line at
# `note_speed == 1.0`. Tuned for a comfortable ~1.5 s read at default speed;
# calibration / difficulty may scale it via `note_speed`.
const BASE_APPROACH_MS := 1500.0

# Smallest speed we divide by, so a bad config can never produce an infinite or
# zero approach window.
const MIN_NOTE_SPEED := 0.05

var _chart: Chart = null
var _notes: Array[ChartNote] = []
var _approach_ms: float = BASE_APPROACH_MS
# Index of the next note not yet handed out by poll_spawns(). Everything before
# it has already entered the playfield (or been skipped past by a seek).
var _cursor: int = 0

# Arms the spawner for a chart at a given cosmetic note speed. Resets the
# schedule to the start of the song.
func setup(chart: Chart, note_speed: float = 1.0) -> void:
	_chart = chart
	_notes = chart.notes if chart != null else ([] as Array[ChartNote])
	set_note_speed(note_speed)
	reset()

# Updates the cosmetic scroll speed (-> approach window). Does NOT move the
# cursor; a live speed change keeps the same notes scheduled, only faster/slower.
func set_note_speed(note_speed: float) -> void:
	_approach_ms = BASE_APPROACH_MS / maxf(note_speed, MIN_NOTE_SPEED)

# The current approach window in ms (travel time spawn edge -> judgment line).
func approach_ms() -> float:
	return _approach_ms

func note_count() -> int:
	return _notes.size()

func note_at(index: int) -> ChartNote:
	return _notes[index]

# The song time (ms) at which `index` should appear at the spawn edge.
func spawn_time_ms(index: int) -> float:
	return float(_notes[index].t_ms) - _approach_ms

# Approach progress of `index` at song time `t`: 0.0 at spawn, 1.0 at the
# judgment line, > 1.0 once past it. Not clamped — the renderer decides.
func progress_for(index: int, song_time_ms: float) -> float:
	if _approach_ms <= 0.0:
		return 1.0
	return (song_time_ms - spawn_time_ms(index)) / _approach_ms

# Returns the indices of every note whose spawn time has been reached at or
# before `song_time_ms` and that has not been handed out yet, in ascending
# order. Monotonic: each note is returned exactly once per pass over the song.
# Call every frame; after reset()/resync() the first call returns the backlog of
# notes already in flight so the playfield can re-populate (SPEC §5 seek).
func poll_spawns(song_time_ms: float) -> Array[int]:
	var out: Array[int] = []
	while _cursor < _notes.size() and song_time_ms >= spawn_time_ms(_cursor):
		out.append(_cursor)
		_cursor += 1
	return out

# Rewinds the schedule to the start of the song (restart, SPEC §4/§5).
func reset() -> void:
	_cursor = 0

# Repositions the cursor for a seek to `song_time_ms` (SPEC §5): the next note
# to spawn is the first one still pending at that time, i.e. the first whose
# `t_ms >= song_time_ms`. Notes already past their hit time are treated as
# consumed and will not re-spawn; notes mid-approach are returned by the next
# poll_spawns(song_time_ms) call because their spawn time is already <= t.
func resync(song_time_ms: float) -> void:
	_cursor = 0
	while _cursor < _notes.size() and float(_notes[_cursor].t_ms) < song_time_ms:
		_cursor += 1

# Number of notes not yet handed out (diagnostics / tests).
func pending_count() -> int:
	return _notes.size() - _cursor
