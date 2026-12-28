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

## AdMob (iOS) — identifiers

Configured in `ad_config.gd` (not secret; they ship in the binary):

- **App ID:** `ca-app-pub-5941269792119907~4741072508`
- **Rewarded interstitial unit (live):** `ca-app-pub-5941269792119907/4812748364`
- **Test unit (dev/editor):** Google's public `…/6978759866`

`AdConfig.rewarded_unit_id()` returns the **test** unit in debug/editor and the
**live** unit only in a release build — requesting live ads during development is
an AdMob policy violation that can suspend the account.

## Going to production (iOS)

`AdmobRewardedAds` is written; it's inert until the native iOS plugin is wired
(exactly like the StoreKit `AppleStoreKitBridge` scaffold). To light it up:

1. **Add the iOS AdMob plugin** (a Godot iOS plugin wrapping the Google Mobile
   Ads SDK) that registers an Engine singleton named **`SongMoneyAdMob`** exposing:
   - `show_rewarded(ad_unit_id: String)` — load **and** show a rewarded
     interstitial, always emitting one terminal result.
   - signal `rewarded_result(result: Dictionary)` →
     `{ "status": "earned"|"cancelled"|"failed", "error": String }`.
   It must emit `earned` only from the SDK's genuine user-earned-reward callback.
2. **Info.plist:** add `GADApplicationIdentifier` =
   `ca-app-pub-5941269792119907~4741072508`, plus the `SKAdNetworkItems` Google
   requires (see the Google Mobile Ads iOS setup docs), and App Tracking
   Transparency usage string if you request personalized ads.
3. That's it — `RewardedAds.make_default()` auto-selects `AdmobRewardedAds` once
   the `SongMoneyAdMob` singleton is present; otherwise it stays on `DevRewardedAds`.

Apple IAP remains the only purchase path (SPEC); rewarded ads are a separate,
non-purchase refill and must never be presented as a purchase.
