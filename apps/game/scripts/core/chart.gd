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
