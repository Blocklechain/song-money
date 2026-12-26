# TourLiveops — pure, time-gated content selection for the World Tour (Phase H;
# docs/design/world-tour-meta.md §6). Decides which seasonal co-op events /
# limited boards are live right now from config + a server-provided clock. Pure
# and deterministic (the caller passes `now`), so it is fully unit-testable.
#
# This is the LIVEOPS mechanism (rotate content without a client update). The
# IAP side (buying an Encore refill) is gated behind the existing StoreProvider
# seam and is documented, not hard-coded to any Apple product here.
class_name TourLiveops
extends RefCounted

# Parse an ISO-8601 timestamp to unix seconds, or -1 when absent/invalid.
static func _unix(iso) -> int:
	if iso == null:
		return -1
	var s := String(iso).strip_edges()
	if s == "":
		return -1
	# Godot's ISO parser wants "YYYY-MM-DDTHH:MM:SS" and chokes on a trailing
	# "Z"/offset. Timestamps from the server are UTC, so drop the zone marker.
	if s.ends_with("Z"):
		s = s.substr(0, s.length() - 1)
	var plus := s.find("+")
	if plus > 10:
		s = s.substr(0, plus)
	var t := Time.get_unix_time_from_datetime_string(s)
	return int(t) if t > 0 else -1

# Is this event live at `now_unix`? active flag + started + not yet ended.
static func is_live(event: Dictionary, now_unix: int) -> bool:
	if not bool(event.get("active", true)):
		return false
	var start := _unix(event.get("starts_at", null))
	if start >= 0 and now_unix < start:
		return false
	var end := _unix(event.get("ends_at", null))
	if end >= 0 and now_unix >= end:
		return false
	return true

# The subset of `events` live at `now_unix`.
static func active_events(events: Array, now_unix: int) -> Array:
	var out: Array = []
	for e in events:
		if e is Dictionary and is_live(e, now_unix):
			out.append(e)
	return out

# Seconds until this event ends, or -1 when it has no end (evergreen).
static func seconds_remaining(event: Dictionary, now_unix: int) -> int:
	var end := _unix(event.get("ends_at", null))
	if end < 0:
		return -1
	return maxi(0, end - now_unix)

# The featured event: of the live ones, the soonest to end (urgency), with an
# evergreen event only if nothing is time-limited. {} when none are live.
static func featured(events: Array, now_unix: int) -> Dictionary:
	var live := active_events(events, now_unix)
	if live.is_empty():
		return {}
	var best: Dictionary = {}
	var best_rem := -1
	for e in live:
		var rem := seconds_remaining(e, now_unix)
		if rem >= 0 and (best_rem < 0 or rem < best_rem):
			best_rem = rem
			best = e
	return best if not best.is_empty() else live[0]
