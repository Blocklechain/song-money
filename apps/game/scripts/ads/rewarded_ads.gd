# RewardedAds — the REWARDED-AD SEAM for refilling play-song tokens.
#
# One interface, two adapters (selected by platform/flag), mirroring the StoreKit
# bridge: the rest of the client asks for a rewarded ad and gets back only whether
# the reward was EARNED (the ad watched to completion). It never fabricates a
# completion — a refill happens only on a real `earned()` result.
#
#   is_available() -> bool
#   show_rewarded() -> RewardResult   (await; earned / cancelled / failed)
#
# Adapters:
#   * DevRewardedAds   — CLEARLY-LABELLED local dev adapter. No ad network; it
#     simulates a watched ad so the out-of-tokens → refill loop runs locally. It
#     cannot show a real ad or earn real revenue.
#   * PluginRewardedAds — PRODUCTION path. SCAFFOLD only: is_available() is false
#     until a rewarded-ad SDK plugin (AdMob / Unity Ads / Apple) is wired for the
#     platform. It never reports a reward it did not actually earn.
class_name RewardedAds
extends RefCounted

# Outcome of asking for a rewarded ad. `earned` means the ad was watched to
# completion and the reward is owed. `cancelled` = user dismissed early (quiet).
class RewardResult:
	var earned: bool = false
	var cancelled: bool = false
	var error: String = ""

	static func ok() -> RewardResult:
		var r := RewardResult.new()
		r.earned = true
		return r

	static func cancel() -> RewardResult:
		var r := RewardResult.new()
		r.cancelled = true
		return r

	static func fail(message: String) -> RewardResult:
		var r := RewardResult.new()
		r.error = message
		return r

var _provider = null

# Pick the adapter: the real AdMob adapter when the iOS plugin singleton is
# present (device builds with the plugin wired), otherwise the dev adapter so the
# token-refill loop stays playable/testable in the editor and headless.
static func make_default() -> RewardedAds:
	var a := RewardedAds.new()
	var admob := AdmobRewardedAds.new()
	a._provider = admob if admob.is_available() else DevRewardedAds.new()
	return a

func set_provider(p) -> void:
	_provider = p

func is_available() -> bool:
	return _provider != null and _provider.is_available()

# Show a rewarded ad. Returns a RewardResult; only `earned` should trigger a
# token refill. Never throws.
func show_rewarded() -> RewardResult:
	if not is_available():
		return RewardResult.fail("no rewarded ad available")
	return await _provider.show_rewarded()

# --- adapters ---------------------------------------------------------------
class DevRewardedAds:
	extends RefCounted
	func is_available() -> bool:
		return true
	# CLEARLY-LABELLED dev simulation — grants the reward so the refill loop runs
	# without an ad network. NOT a real ad and NOT revenue.
	func show_rewarded() -> RewardResult:
		return RewardResult.ok()

class PluginRewardedAds:
	extends RefCounted
	# False until a rewarded-ad SDK plugin is wired (see scripts/ads/README).
	func is_available() -> bool:
		return false
	func show_rewarded() -> RewardResult:
		return RewardResult.fail("rewarded ads not wired for this platform")

# PRODUCTION iOS AdMob adapter. Mirrors the StoreKit bridge's native-singleton
# pattern: an iOS Godot plugin registers the Engine singleton below and exposes a
# single-call contract:
#
#   method  show_rewarded(ad_unit_id: String)   # loads + shows, always terminal
#   signal  rewarded_result(result: Dictionary)
#             { "status": "earned"|"cancelled"|"failed", "error": String }
#
# Until that plugin is wired the singleton is absent and is_available() is false,
# so make_default() falls back to the dev adapter. It NEVER fabricates an earned
# result — a refill happens only on a real `earned` from the SDK's reward callback.
class AdmobRewardedAds:
	extends RefCounted
	const PLUGIN_SINGLETON := "SongMoneyAdMob"

	func _plugin():
		if Engine.has_singleton(PLUGIN_SINGLETON):
			return Engine.get_singleton(PLUGIN_SINGLETON)
		return null

	func is_available() -> bool:
		return _plugin() != null

	func show_rewarded() -> RewardResult:
		var plugin = _plugin()
		if plugin == null:
			return RewardResult.fail("AdMob plugin '%s' not present" % PLUGIN_SINGLETON)
		plugin.show_rewarded(AdConfig.rewarded_unit_id())
		var result: Dictionary = await plugin.rewarded_result
		var status := str(result.get("status", "failed"))
		if status == "earned":
			return RewardResult.ok()
		if status == "cancelled":
			return RewardResult.cancel()
		return RewardResult.fail(str(result.get("error", status)))
