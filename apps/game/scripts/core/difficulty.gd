# Difficulty — mirrors packages/contracts Difficulty ("easy" | "medium" | "hard")
# (SPEC §6). On-wire representation is the lowercase string; this helper provides
# a GDScript enum plus string <-> enum conversion and display labels.
class_name Difficulty
extends RefCounted

enum Tier { EASY, MEDIUM, HARD }

const EASY := "easy"
const MEDIUM := "medium"
const HARD := "hard"

# All valid on-wire string values, in contract/ascending-difficulty order.
const VALUES := [EASY, MEDIUM, HARD]

static func is_valid(value: String) -> bool:
	return VALUES.has(value)

static func to_enum(value: String) -> Tier:
	match value:
		EASY:
			return Tier.EASY
		MEDIUM:
			return Tier.MEDIUM
		HARD:
			return Tier.HARD
		_:
			push_error("Difficulty.to_enum: invalid difficulty '%s'" % value)
			return Tier.EASY

static func to_str(tier: Tier) -> String:
	match tier:
		Tier.EASY:
			return EASY
		Tier.MEDIUM:
			return MEDIUM
		Tier.HARD:
			return HARD
		_:
			return EASY

static func label(value: String) -> String:
	# Human-facing, title-cased label for UI.
	return value.capitalize()
