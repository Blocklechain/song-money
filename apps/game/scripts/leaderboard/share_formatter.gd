# ShareFormatter — builds a shareable public-leaderboard URL + text from a
# ScoreDTO.ShareableResult (SPEC §2C / §21 Phase-4 "shareable results").
#
# PURE (no network, no tree) so it is unit-tested directly. The game never
# fabricates a rank for a share card — it formats only what the server returned
# via GET /scores/:id/share (which 404s for flagged/unpublished submissions, so a
# share card exists ONLY for an accepted, visible result — SPEC §16).
#
# The public website that renders the shared card is apps/leaderboards (SPEC §2C,
# owned by the public-leaderboards build agent). Its base URL is deployment-
# specific; the server-provided `share_path` (e.g. "/r/<submission_id>") is the
# canonical, stable part. We join a configured base to that path.
class_name ShareFormatter
extends RefCounted

# Env var carrying the public leaderboards website origin (set by a real build).
const ENV_WEB_URL := "SONGMONEY_LEADERBOARD_WEB_URL"
# Clearly-labelled LOCAL-DEV default — the leaderboards Next.js dev host (:3001;
# :3000 is the artist portal). NEVER a production URL; a real build injects one.
const DEFAULT_LOCAL_WEB_URL := "http://localhost:3001"

# Resolve the public website base URL (env override → labelled local-dev default).
static func web_base_url() -> String:
	var env := OS.get_environment(ENV_WEB_URL)
	if env != "":
		return env.rstrip("/")
	return DEFAULT_LOCAL_WEB_URL

# Absolute public URL for a shareable result. `base` defaults to web_base_url();
# pass one explicitly to keep the builder pure/testable. Falls back to a canonical
# "/r/<submission_id>" path when the server omitted share_path.
static func share_url(result: ScoreDTO.ShareableResult, base := "") -> String:
	if result == null:
		return ""
	var root := (base if base != "" else web_base_url()).rstrip("/")
	var path := result.share_path
	if path == "" and result.submission_id != "":
		path = "/r/" + result.submission_id
	if path != "" and not path.begins_with("/"):
		path = "/" + path
	return root + path

# One-line human share caption. Honest: only names a rank when the server gave one.
static func share_text(result: ScoreDTO.ShareableResult) -> String:
	if result == null:
		return ""
	var diff := Difficulty.label(result.difficulty).to_upper()
	var line := "I scored %s (%s · %s) on \"%s\"" % [
		group_thousands(result.score), result.grade, accuracy_text(result.accuracy), result.song_title,
	]
	if result.artist_name != "":
		line += " by %s" % result.artist_name
	line += " [%s]" % diff
	if result.has_rank and result.rank > 0:
		line += " — ranked #%d" % result.rank
	if result.perfect_play:
		line += " · PERFECT PLAY"
	elif result.full_combo:
		line += " · FULL COMBO"
	line += " on song.money Rhythm!"
	return line

# A ready-to-share payload: title, text, url (what a native share-sheet needs).
static func share_payload(result: ScoreDTO.ShareableResult, base := "") -> Dictionary:
	return {
		"title": "song.money Rhythm",
		"text": share_text(result),
		"url": share_url(result, base),
	}

# Text + URL joined for a plain copy/paste fallback (no native share sheet).
static func share_blurb(result: ScoreDTO.ShareableResult, base := "") -> String:
	var t := share_text(result)
	var u := share_url(result, base)
	if t == "":
		return u
	if u == "":
		return t
	return "%s\n%s" % [t, u]

# --- small pure formatters (shared by the board/profile/placement UI) -------

# 0..1 accuracy → "99.85%".
static func accuracy_text(accuracy: float) -> String:
	return "%.2f%%" % (clampf(accuracy, 0.0, 1.0) * 100.0)

# Group an integer with comma thousands separators ("998500" → "998,500").
static func group_thousands(value: int) -> String:
	var neg := value < 0
	var digits := str(absi(value))
	var out := ""
	var count := 0
	for i in range(digits.length() - 1, -1, -1):
		out = digits[i] + out
		count += 1
		if count % 3 == 0 and i > 0:
			out = "," + out
	return ("-" + out) if neg else out

# Ordinal rank label ("1st", "2nd", "23rd", "#111").
static func rank_label(rank: int) -> String:
	if rank <= 0:
		return "—"
	var mod100 := rank % 100
	var suffix := "th"
	if mod100 < 11 or mod100 > 13:
		match rank % 10:
			1: suffix = "st"
			2: suffix = "nd"
			3: suffix = "rd"
	return "%d%s" % [rank, suffix]
