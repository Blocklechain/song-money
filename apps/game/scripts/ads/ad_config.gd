# AdConfig — AdMob identifiers for the rewarded-ad refill (not secret; these ship
# inside the app binary by design).
#
# IMPORTANT: debug/editor builds use GOOGLE'S official TEST ad unit, never the
# live unit. Requesting live ads during development is an AdMob policy violation
# that can get the account suspended, so rewarded_unit_id() returns the test unit
# unless this is a release build.
class_name AdConfig
extends RefCounted

# AdMob App ID (goes in iOS Info.plist as GADApplicationIdentifier — see
# scripts/ads/README.md). The "~" form is the app id; the "/" form is an ad unit.
const APP_ID := "ca-app-pub-5941269792119907~4741072508"

# Live rewarded-interstitial ad unit (used only in release builds).
const REWARDED_INTERSTITIAL_UNIT_ID := "ca-app-pub-5941269792119907/4812748364"

# Google's public TEST rewarded-interstitial unit — safe to hammer in dev.
# https://developers.google.com/admob/ios/test-ads
const TEST_REWARDED_INTERSTITIAL_UNIT_ID := "ca-app-pub-3940256099942544/6978759866"

# The ad unit to request: the live unit only in a release (non-debug) build,
# otherwise the test unit. Keeps development from touching live inventory.
static func rewarded_unit_id() -> String:
	if OS.has_feature("release") and not OS.is_debug_build():
		return REWARDED_INTERSTITIAL_UNIT_ID
	return TEST_REWARDED_INTERSTITIAL_UNIT_ID

static func is_test_unit() -> bool:
	return rewarded_unit_id() == TEST_REWARDED_INTERSTITIAL_UNIT_ID
