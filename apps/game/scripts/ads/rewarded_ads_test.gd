# rewarded_ads_test.gd — the rewarded-ad seam used to refill play tokens. The dev
# adapter simulates a watched ad; the production adapter is an unavailable scaffold
# that never fabricates a reward.
extends TestBase

func test_result_constructors() -> void:
	assert_true(RewardedAds.RewardResult.ok().earned, "ok() is earned")
	assert_false(RewardedAds.RewardResult.ok().cancelled)
	assert_true(RewardedAds.RewardResult.cancel().cancelled, "cancel() is cancelled")
	assert_false(RewardedAds.RewardResult.cancel().earned)
	var f := RewardedAds.RewardResult.fail("x")
	assert_false(f.earned)
	assert_eq(f.error, "x")

func test_dev_adapter_earns() -> void:
	var ads := RewardedAds.make_default()  # dev adapter
	assert_true(ads.is_available(), "dev adapter is available")
	var r: RewardedAds.RewardResult = await ads.show_rewarded()
	assert_true(r.earned, "dev adapter simulates a completed ad")

func test_plugin_scaffold_unavailable() -> void:
	var ads := RewardedAds.new()
	ads.set_provider(RewardedAds.PluginRewardedAds.new())
	assert_false(ads.is_available(), "production scaffold is not wired yet")
	var r: RewardedAds.RewardResult = await ads.show_rewarded()
	assert_false(r.earned, "unavailable provider never earns a reward")
	assert_false(r.error.is_empty(), "reports why")

func test_no_provider_is_safe() -> void:
	var ads := RewardedAds.new()  # no provider set
	assert_false(ads.is_available())
	var r: RewardedAds.RewardResult = await ads.show_rewarded()
	assert_false(r.earned, "no provider → no reward, no crash")

func test_admob_adapter_unavailable_without_plugin() -> void:
	# No iOS AdMob plugin singleton in the editor/headless → unavailable, never
	# fabricates a reward.
	var admob := RewardedAds.AdmobRewardedAds.new()
	assert_false(admob.is_available(), "AdMob adapter inert without the iOS plugin")
	var r: RewardedAds.RewardResult = await admob.show_rewarded()
	assert_false(r.earned, "unavailable AdMob never earns")

func test_make_default_falls_back_to_dev() -> void:
	# With no AdMob plugin present, make_default() must still give a working
	# (dev) provider so the refill loop is playable.
	var ads := RewardedAds.make_default()
	assert_true(ads.is_available(), "make_default falls back to the dev adapter")

func test_ad_config_uses_test_unit_in_dev() -> void:
	# The editor/headless test run is not a release build, so the TEST unit is used.
	assert_true(AdConfig.is_test_unit(), "dev/editor uses Google's test ad unit")
	assert_eq(AdConfig.rewarded_unit_id(), AdConfig.TEST_REWARDED_INTERSTITIAL_UNIT_ID)
	assert_eq(AdConfig.APP_ID, "ca-app-pub-5941269792119907~4741072508")
