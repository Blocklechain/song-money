# JudgmentWindows — the timing windows that map a hit's absolute timing error
# (|input_time_ms - note_time_ms|, after offset + calibration compensation) to a
# judgment: Perfect / Great / Good / Miss (SPEC §4, docs/SCORING.md).
#
# Windows are CONFIGURABLE (this is an exported Resource so a chart/difficulty or
# an accessibility preset can override them) but must be documented and kept
# consistent across charts so leaderboards compare like with like.
#
# Documented default windows (half-width, i.e. +/- ms around the exact note time):
#     Perfect  <= 25 ms    (tight, osu!-grade)
#     Great    <= 55 ms
#     Good     <= 95 ms
#     Miss      > good_ms, or a note that passed hit_window_ms unhit
# These defaults are the Phase-2 starting point locked in docs/SCORING.md; the
# scoring/judgment agents may re-tune the numbers, but the semantics (nested,
# ascending, symmetric windows) are fixed.
class_name JudgmentWindows
extends Resource

enum Judgment { PERFECT, GREAT, GOOD, MISS, NONE }

@export var perfect_ms: float = 25.0
@export var great_ms: float = 55.0
@export var good_ms: float = 95.0
# A note still unhit once song time passes note.t_ms + miss_ms is judged MISS.
@export var miss_ms: float = 140.0

# The widest window in which a tap is accepted at all; outside it the input does
# not consume a note. Equals good_ms by default (a hit later than Good is a Miss
# only once the note expires past miss_ms).
func hit_window_ms() -> float:
	return good_ms

# Judges a hit whose signed timing error is delta_ms (positive = late).
# Returns NONE when the hit is outside the acceptance window entirely.
func judge(delta_ms: float) -> Judgment:
	var e := absf(delta_ms)
	if e <= perfect_ms:
		return Judgment.PERFECT
	if e <= great_ms:
		return Judgment.GREAT
	if e <= good_ms:
		return Judgment.GOOD
	return Judgment.NONE

static func judgment_to_str(j: Judgment) -> String:
	match j:
		Judgment.PERFECT:
			return "perfect"
		Judgment.GREAT:
			return "great"
		Judgment.GOOD:
			return "good"
		Judgment.MISS:
			return "miss"
		_:
			return "none"

# Convenience factory for the documented defaults.
static func defaults() -> JudgmentWindows:
	return JudgmentWindows.new()

# --- Adaptive / assist tiers (SPEC §9 difficulty scaling) -------------------
# Widening the windows makes timing more forgiving WITHOUT changing the chart —
# the lever for "too hard" in CASUAL play and for accessibility. Ranked play
# (leaderboard integrity) always uses level 0, which is byte-identical to
# defaults(), so comparability and the locked Phase-2 numbers are preserved.
#
# Level 0 Strict (ranked)   ×1.0   25 / 55 / 95 / 140
# Level 1 Normal (default casual) ×1.3
# Level 2 Relaxed           ×1.6
# Level 3 Easy              ×2.0
# Level 4 Beginner          ×2.6
const ASSIST_FACTORS: Array[float] = [1.0, 1.3, 1.6, 2.0, 2.6]
const ASSIST_NAMES: Array[String] = ["Strict", "Normal", "Relaxed", "Easy", "Beginner"]

# A copy of these windows with every threshold multiplied by `factor` (>= 1.0
# widens / eases). The nested, ascending, symmetric semantics are preserved.
func scaled(factor: float) -> JudgmentWindows:
	var w := JudgmentWindows.new()
	var f: float = maxf(0.1, factor)
	w.perfect_ms = perfect_ms * f
	w.great_ms = great_ms * f
	w.good_ms = good_ms * f
	w.miss_ms = miss_ms * f
	return w

# The documented defaults eased to the given assist level (0 == defaults()).
static func for_assist(level: int) -> JudgmentWindows:
	var lvl := clampi(level, 0, ASSIST_FACTORS.size() - 1)
	return JudgmentWindows.defaults().scaled(ASSIST_FACTORS[lvl])

static func assist_name(level: int) -> String:
	var lvl := clampi(level, 0, ASSIST_NAMES.size() - 1)
	return ASSIST_NAMES[lvl]

static func max_assist_level() -> int:
	return ASSIST_FACTORS.size() - 1
