# WeeklyRewards — the special prizes for the WEEKLY leaderboard. Pure + tree-free:
# computes the current competition week from a unix timestamp and maps a final rank
# to its prize (coins, dice, card packs, and sometimes a guaranteed Legendary pack
# or an exclusive card). The ranking feed itself is the existing leaderboard/ranked
# system (scope "weekly"); this only describes + resolves the rewards, and records
# which weeks a player has already claimed so a prize is granted exactly once.
class_name WeeklyRewards
extends RefCounted

const WEEK_SECONDS := 604800            # 7 * 24 * 3600
# Anchor: Mon 2024-01-01 00:00:00 UTC (a Monday) so week 0 starts on a Monday.
const ANCHOR_UNIX := 1704067200

# Competition week id for a unix time (integer weeks since the Monday anchor).
static func week_id(unix_time: int) -> int:
	return int(floor(float(unix_time - ANCHOR_UNIX) / float(WEEK_SECONDS)))

# Seconds remaining in the current week (for a countdown display).
static func seconds_left(unix_time: int) -> int:
	var into := (unix_time - ANCHOR_UNIX) % WEEK_SECONDS
	if into < 0:
		into += WEEK_SECONDS
	return WEEK_SECONDS - into

# Prize for a final `rank` (1 = first). Returns {coins, dice, packs, pack_kind,
# exclusive_card, title}. Rank <= 0 (unranked) earns nothing.
static func reward_for_rank(rank: int) -> Dictionary:
	if rank <= 0:
		return {"coins": 0, "dice": 0, "packs": 0, "pack_kind": "", "exclusive_card": false, "title": "Unranked"}
	if rank == 1:
		return {"coins": 10000, "dice": 150, "packs": 1, "pack_kind": "legendary", "exclusive_card": true, "title": "Champion"}
	if rank <= 3:
		return {"coins": 6000, "dice": 90, "packs": 1, "pack_kind": "premium", "exclusive_card": true, "title": "Podium"}
	if rank <= 10:
		return {"coins": 3000, "dice": 50, "packs": 1, "pack_kind": "premium", "exclusive_card": false, "title": "Top 10"}
	if rank <= 50:
		return {"coins": 1500, "dice": 25, "packs": 1, "pack_kind": "standard", "exclusive_card": false, "title": "Top 50"}
	if rank <= 100:
		return {"coins": 800, "dice": 12, "packs": 1, "pack_kind": "standard", "exclusive_card": false, "title": "Top 100"}
	# Everyone who placed gets a participation pack.
	return {"coins": 300, "dice": 5, "packs": 1, "pack_kind": "starter", "exclusive_card": false, "title": "Ranked"}

# Has `week` already been claimed in this state's claim log?
static func is_claimed(claimed_weeks: Array, week: int) -> bool:
	return claimed_weeks.has(week)
