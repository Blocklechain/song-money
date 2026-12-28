# Rewarded ads (`scripts/ads`)

`RewardedAds` is the seam for **rewarded ads**, used to refill the player's
play-song tokens (`BoardState.play_tokens`, max 5): when the player runs out, the
board offers "watch an ad to refill to 5", and only an **earned** result tops the
tokens back up.

One interface, two adapters (same shape as the StoreKit bridge):

- **`DevRewardedAds`** — clearly-labelled local dev adapter. No ad network; it
  simulates a watched ad so the out-of-tokens → refill loop is playable and
  testable locally. `make_default()` uses this. It earns no real revenue.
- **`PluginRewardedAds`** — production path, **scaffold only**: `is_available()`
  is `false` until a rewarded-ad SDK plugin (AdMob / Unity Ads / Apple) is wired
  for the platform. It never reports a reward it did not actually earn.

## Going to production

1. Add a rewarded-ad SDK (e.g. an AdMob Godot plugin), configure the ad unit id.
2. Implement a provider with `is_available()` + `show_rewarded() -> RewardResult`
   that returns `RewardResult.ok()` only on the SDK's genuine reward callback,
   `cancel()` on early dismiss, `fail()` otherwise.
3. Swap it into `RewardedAds.make_default()` (or inject via `set_provider`) behind
   a platform/flag check, leaving `DevRewardedAds` for editor/dev.

Apple IAP remains the only purchase path (SPEC); rewarded ads are a separate,
non-purchase refill and must never be presented as a purchase.
