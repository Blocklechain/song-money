# Chart — a complete, versioned, immutable rhythm chart, mirroring
# packages/contracts Chart and docs/CHART_FORMAT.md (SPEC §6).
#
# Generated once on the server, cached, distributed as stored data, and NEVER
# re-analyzed on device. Instances are produced by ChartLoader, which performs
# the full validity check from CHART_FORMAT.md before returning a Chart; a Chart
# object in hand is therefore already structurally valid.
class_name Chart
extends RefCounted

# Fixed four-lane layout for portrait mobile (SPEC §4). Explicit so the client
# never assumes.
const LANE_COUNT := 4

var chart_id: String = ""
var song_id: String = ""
var difficulty: String = Difficulty.EASY
var algorithm_version: String = ""
var chart_version: int = 1
var audio_duration_ms: int = 0
# Leading-silence / sync offset applied before note times (may be negative).
var offset_ms: int = 0
var lanes: int = LANE_COUNT
var notes: Array[ChartNote] = []
var max_score: int = 0
var note_count: int = 0
var content_hash: String = ""

func duration_ms() -> int:
	return audio_duration_ms

# A time-limited copy for the board's "play-song" CLIPS — the 60-second Emblade
# clips played for dice (Play Music + card replays), as opposed to the full-track
# Emblade's Challenge. Keeps notes that start before `ms`, caps audio_duration_ms
# (the Conductor's completion threshold, so the song ends at the clip point), and
# recomputes note_count. max_score stays at the format's fixed value — scoring is
# per-note, so a shorter clip just weights each note more. Returns self unchanged
# for a non-positive clip or one no shorter than the track.
func clipped(ms: int) -> Chart:
	if ms <= 0 or ms >= audio_duration_ms:
		return self
	var c := Chart.new()
	c.chart_id = chart_id
	c.song_id = song_id
	c.difficulty = difficulty
	c.algorithm_version = algorithm_version
	c.chart_version = chart_version
	c.audio_duration_ms = ms
	c.offset_ms = offset_ms
	c.lanes = lanes
	c.max_score = max_score
	c.content_hash = content_hash
	var kept: Array[ChartNote] = []
	for n in notes:
		if n.t_ms < ms:
			kept.append(n)
	c.notes = kept
	c.note_count = kept.size()
	return c

func to_dict() -> Dictionary:
	var note_dicts: Array = []
	for n in notes:
		note_dicts.append(n.to_dict())
	return {
		"chart_id": chart_id,
		"song_id": song_id,
		"difficulty": difficulty,
		"algorithm_version": algorithm_version,
		"chart_version": chart_version,
		"audio_duration_ms": audio_duration_ms,
		"offset_ms": offset_ms,
		"lanes": lanes,
		"notes": note_dicts,
		"max_score": max_score,
		"note_count": note_count,
		"content_hash": content_hash,
	}
