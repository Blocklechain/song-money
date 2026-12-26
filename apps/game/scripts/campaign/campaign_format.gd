# CampaignFormat — pure, SERVER-TIME-ONLY display helpers for the in-game campaign
# UI (SPEC §11). Shared by the campaign page and the home discovery rows so the
# two surfaces format a campaign's time-remaining, status chip and counts the
# SAME way (SPEC §17 "one system").
#
# Every time value here is derived from a SERVER reference time the campaign
# payload carries (CampaignDTO.Summary.server_time), NEVER the device clock — so a
# wrong device clock can never make an expired campaign look live or vice-versa
# (SPEC §11/§16). These are display formatters only: they never grant, activate or
# expire anything; the authoritative status is the server string.
class_name CampaignFormat
extends RefCounted

# ---- status chip ----------------------------------------------------------

# A short UPPER-CASE status chip label from the campaign's SERVER-derived live
# status (mirrors the server auto-activate/expire rule — SPEC §11).
static func status_chip(summary) -> String:
	match _status_of(summary):
		CampaignDTO.STATUS_ACTIVE: return "LIVE"
		CampaignDTO.STATUS_SCHEDULED: return "SCHEDULED"
		CampaignDTO.STATUS_EXPIRED: return "ENDED"
		_: return "DRAFT"

# The accent colour for a status chip (brand palette — SmTheme).
static func status_color(summary) -> Color:
	match _status_of(summary):
		CampaignDTO.STATUS_ACTIVE: return SmTheme.GREEN
		CampaignDTO.STATUS_SCHEDULED: return SmTheme.AMBER
		CampaignDTO.STATUS_EXPIRED: return SmTheme.MUTED
		_: return SmTheme.MUTED

# ---- time remaining -------------------------------------------------------

# A human time-remaining label, measured against the payload's SERVER time:
#   * expired              → "Ended"
#   * scheduled (future)   → "Starts in <dur>"  (or "Scheduled" with no start)
#   * active, open-ended   → "Ongoing"
#   * active, with a window→ "<dur> left"
static func time_remaining_label(summary) -> String:
	if summary == null:
		return ""
	var now: int = summary.server_now_unix()
	match _status_of(summary):
		CampaignDTO.STATUS_EXPIRED:
			return "Ended"
		CampaignDTO.STATUS_SCHEDULED:
			var starts: int = summary.starts_unix()
			if starts > now:
				return "Starts in %s" % duration_text((starts - now) * 1000)
			return "Scheduled"
		_:
			var ms: int = summary.time_remaining_ms(now)
			if ms == CampaignDTO.NO_TIME_REMAINING:
				return "Ongoing"
			return "%s left" % duration_text(ms)

# Format a non-negative millisecond span coarsely for display: "Nd Nh" / "Nh Nm"
# / "Nm" (and "0m" at/under a minute). Pure.
static func duration_text(ms: int) -> String:
	var total_s: int = int(max(0, ms) / 1000.0)
	var days: int = total_s / 86400
	var hours: int = (total_s % 86400) / 3600
	var minutes: int = (total_s % 3600) / 60
	if days > 0:
		return "%dd %dh" % [days, hours]
	if hours > 0:
		return "%dh %dm" % [hours, minutes]
	return "%dm" % minutes

# ---- counts ---------------------------------------------------------------

# A compact meta line for a campaign card ("3 tracks · 1 free").
static func counts_line(summary) -> String:
	if summary == null:
		return ""
	var parts: Array[String] = []
	var tracks: int = summary.track_count
	parts.append("%d track%s" % [tracks, "" if tracks == 1 else "s"])
	if summary.free_unlock_count > 0:
		parts.append("%d free" % summary.free_unlock_count)
	return "   ·   ".join(parts)

# ---- internals ------------------------------------------------------------

# The SERVER-derived live status, falling back to the authoritative server string
# when the payload carries no server reference time (so a bad clock can't flip it).
static func _status_of(summary) -> String:
	if summary == null:
		return CampaignDTO.STATUS_DRAFT
	if summary.server_time != "":
		return summary.live_status()
	return summary.status_label()
