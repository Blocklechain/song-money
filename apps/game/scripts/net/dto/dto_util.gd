# DtoUtil — tiny defensive readers shared by the Phase-3 DTO mirrors.
#
# Server JSON is already validated server-side against @songmoney/contracts
# (the single source of truth — SPEC §17), but the client still reads it
# defensively so a missing/renamed field degrades to a sane default instead of
# crashing a UI scene. Mirrors never trust a value for anything that moves real
# money — balances and purchase outcomes are authoritative on the server (SPEC
# §10); these helpers only shape presentational data.
class_name DtoUtil
extends RefCounted

# String field with default.
static func s(d: Dictionary, key: String, def := "") -> String:
	if not d.has(key) or d[key] == null:
		return def
	return str(d[key])

# Nullable string: returns "" sentinel absent, or the string; use has_s for presence.
static func sn(d: Dictionary, key: String) -> String:
	if not d.has(key) or d[key] == null:
		return ""
	return str(d[key])

# Int field with default (coerces floats/strings).
static func i(d: Dictionary, key: String, def := 0) -> int:
	if not d.has(key) or d[key] == null:
		return def
	var v = d[key]
	if v is int:
		return v
	if v is float:
		return int(v)
	if v is String and v.is_valid_int():
		return v.to_int()
	if v is String and v.is_valid_float():
		return int(v.to_float())
	return def

# Float field with default.
static func f(d: Dictionary, key: String, def := 0.0) -> float:
	if not d.has(key) or d[key] == null:
		return def
	var v = d[key]
	if v is float or v is int:
		return float(v)
	if v is String and v.is_valid_float():
		return v.to_float()
	return def

# Bool field with default. Accepts real bools and the query-string strings.
static func b(d: Dictionary, key: String, def := false) -> bool:
	if not d.has(key) or d[key] == null:
		return def
	var v = d[key]
	if v is bool:
		return v
	if v is String:
		return v == "true"
	if v is int or v is float:
		return float(v) != 0.0
	return def

# Array field (returns an empty Array when absent/null/not-an-array).
static func arr(d: Dictionary, key: String) -> Array:
	if not d.has(key) or not (d[key] is Array):
		return []
	return d[key]

# Nested dictionary (returns {} when absent/null/not-a-dict).
static func obj(d: Dictionary, key: String) -> Dictionary:
	if not d.has(key) or not (d[key] is Dictionary):
		return {}
	return d[key]

# True when the key is present and non-null (for nullable fields).
static func has_value(d: Dictionary, key: String) -> bool:
	return d.has(key) and d[key] != null
