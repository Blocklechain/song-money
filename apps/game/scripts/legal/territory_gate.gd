# TerritoryGate — license Territory check for Tencent Hunyuan3D-generated assets.
#
# The Tencent Hunyuan 3D 2.0 Community License grants rights only within a
# "Territory" that EXCLUDES the European Union, the United Kingdom, and South
# Korea, and forbids using/displaying the model's Output (the generated meshes)
# outside that Territory. song.money ships worldwide, so:
#
#   1. The AUTHORITATIVE gate is App Store Connect territory availability — the
#      app is withdrawn from EU/UK/SK stores (a manual ASC step, see
#      THIRD_PARTY_NOTICES.md). Nothing in code can override store availability.
#   2. This gate is DEFENCE-IN-DEPTH: even on an in-Territory store, if the
#      device's region resolves to an excluded country we DO NOT load the
#      Hunyuan-generated GLBs — the game falls back to the fully-owned procedural
#      meshes (CharacterSkins / board tiles / landmarks). So no Hunyuan Output is
#      ever displayed to a user whose region is EU/UK/SK.
#
# Region comes from OS.get_locale() (e.g. "en_GB" -> "GB"). Locale is not a GPS
# fix, but paired with the store-level exclusion it is a sound second line.
class_name TerritoryGate
extends RefCounted

# EU member states (27) + United Kingdom (GB) + South Korea (KR). Note: "SK" is
# Slovakia (an EU member, correctly excluded); South Korea is "KR".
const EXCLUDED_COUNTRIES := {
	"AT": true, "BE": true, "BG": true, "HR": true, "CY": true, "CZ": true,
	"DK": true, "EE": true, "FI": true, "FR": true, "DE": true, "GR": true,
	"HU": true, "IE": true, "IT": true, "LV": true, "LT": true, "LU": true,
	"MT": true, "NL": true, "PL": true, "PT": true, "RO": true, "SK": true,
	"SI": true, "ES": true, "SE": true,
	"GB": true, "UK": true, "KR": true,
}

# Uppercase ISO-3166 country from a locale string ("en_GB" / "de-DE" -> "GB"/"DE").
# Empty if the locale carries no region.
static func country_from_locale(locale: String) -> String:
	var s := locale.replace("-", "_")
	var parts := s.split("_", false)
	if parts.size() < 2:
		return ""
	# The region is the last 2-letter alpha segment (skips script tags like Hant).
	for i in range(parts.size() - 1, 0, -1):
		var p := String(parts[i]).to_upper()
		if p.length() == 2 and p[0] >= "A" and p[0] <= "Z":
			return p
	return ""

static func device_country() -> String:
	return country_from_locale(OS.get_locale())

# True when the device region is inside the licensed Territory (so Hunyuan Output
# may be displayed). Unknown region -> treat as EXCLUDED (fail closed): we only
# show licensed Output where we can affirmatively place the user in the Territory.
static func hunyuan_allowed() -> bool:
	var cc := device_country()
	if cc == "":
		return false
	return not EXCLUDED_COUNTRIES.has(cc)

# True when a given country code is in the Territory (testable without a device).
static func country_allowed(cc: String) -> bool:
	var up := cc.to_upper()
	if up == "":
		return false
	return not EXCLUDED_COUNTRIES.has(up)
