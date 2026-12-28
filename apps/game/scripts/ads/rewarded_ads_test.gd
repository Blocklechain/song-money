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
