# NoteKind — mirrors packages/contracts NoteKind ("tap" | "hold") (SPEC §4, §6).
#
# `tap` is the only kind emitted by chart algorithm v1; `hold` is reserved for
# forward compatibility (see docs/CHART_FORMAT.md). The on-wire representation is
# the lowercase string; this helper provides a GDScript enum plus string <-> enum
# conversion so gameplay code can switch on the enum without stringly-typed bugs.
class_name NoteKind
extends RefCounted

enum Kind { TAP, HOLD }

const TAP := "tap"
const HOLD := "hold"

# All valid on-wire string values, in contract order.
const VALUES := [TAP, HOLD]

static func is_valid(value: String) -> bool:
	return VALUES.has(value)

static func to_enum(value: String) -> Kind:
	match value:
		TAP:
			return Kind.TAP
		HOLD:
			return Kind.HOLD
		_:
			push_error("NoteKind.to_enum: invalid kind '%s'" % value)
			return Kind.TAP

static func to_str(kind: Kind) -> String:
	match kind:
		Kind.TAP:
			return TAP
		Kind.HOLD:
			return HOLD
		_:
			return TAP
