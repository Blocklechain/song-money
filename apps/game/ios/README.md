# apps/game/ios/ — iOS export & TestFlight pipeline (Phase 7 scaffold)

**Status: SCAFFOLD.** Stood up by the Phase-7 OPS/iOS-export scaffold pass. This
directory holds the templates and docs for exporting the Godot 4.7.2 game to iOS
and uploading to TestFlight (SPEC §21.7). Everything here stops exactly at the
line where the project **owner's Apple Developer account** is required — nothing
below fakes a signed build, a provisioning profile, or an upload.

> Pinned engine: **Godot 4.7.2** (SPEC §17). Bundle id: `song.money.alienbeing`.
> `.gitignore` already ignores `apps/game/export_presets.cfg`, `ios/.build/`,
> `*.ipa`, `*.xcarchive`, `*.p8`, `*.mobileprovision`, `*.p12` — so no signing
> material or build output is ever committed.

## Files
| Path | What | Status |
|---|---|---|
| `../export_presets.cfg.example` | iOS export preset template (complete; verified by a real headless export) | copy → `../export_presets.cfg` (ignored), fill the four `__FILL_ME__` signing values |
| `ExportOptions.plist` | `xcodebuild -exportArchive` options template | fill `teamID` + profile name |
| `songmoney-rhythm.storekit` | StoreKit configuration for LOCAL sandbox testing (3 real products) | tracked; attach to the Xcode scheme (no secrets) |
| `fastlane/` | TestFlight `build` / `testflight_upload` / `beta` / `signing` lanes | inert/guard-railed until Apple creds exist |

## The pipeline (and exactly where it is GATED)

**Steps 1–2 build the app locally. Steps 3–5 require the owner's Apple account
and CANNOT be performed or faked by an agent.**

1. **Godot project is export-ready (not gated).** The project imports and runs
   headless today; verify with the headless test runner:
   ```
   godot --headless --path apps/game --script res://tests/run_tests.gd
   ```
   (exit 0 = all pass; current: **470 passed, 0 failed**, visualizer harness
   **10/10**). The one `project.godot` change this pass made — fixing
   `display/window/handheld/orientation` from the legacy string `"portrait"` to
   the Godot-4 int enum `1` so iOS exports portrait (it was exporting landscape;
   see ARCHITECTURE.md) — does not touch autoloads/input/scenes and leaves the
   suite green.

2. **iOS export → Xcode project — VERIFIED up to the Xcode gate.** With the Godot
   **iOS export templates** (4.7.2) installed:
   ```
   # after: cp apps/game/export_presets.cfg.example apps/game/export_presets.cfg
   #        and filling the four __FILL_ME__ signing values (see that file)
   godot --headless --path apps/game --export-release "iOS" ios/build/songmoney-rhythm.xcodeproj
   ```
   This was run headlessly here and **successfully generated** the Xcode project
   (`ios/build/songmoney-rhythm.xcodeproj`), the `.pck`, `PrivacyInfo.xcprivacy`
   (`NSPrivacyTracking=false`), the launch-screen storyboard, the Info.plist
   (portrait-only `UISupportedInterfaceOrientations`, `ITSAppUsesNonExemptEncryption
   =false`, `CFBundleSignature=????`, bundle id `song.money.alienbeing`), and the
   xcframeworks. It then invokes `xcodebuild archive`, which **requires FULL Xcode**
   (not just Command Line Tools) — that is the first hard GATE, and the step fails
   there with `xcode-select: ... requires Xcode`. No stand-in is substituted.
   `ios/build/` is `.gitignore`d (hundreds of MB of generated binaries).

3. **Signing — GATED (Apple account).** A valid **Distribution certificate** and
   **provisioning profile** for `song.money.alienbeing`, plus the **Team ID**. Put
   the Team ID in `export_presets.cfg` and `ExportOptions.plist`; the certificate
   and profile stay in your Keychain / login — never in the repo.

4. **Archive & export IPA — GATED.**
   ```
   xcodebuild -project ios/build/songmoney-rhythm.xcodeproj -scheme songmoney-rhythm \
     -configuration Release -archivePath ios/build/songmoney-rhythm.xcarchive archive
   xcodebuild -exportArchive -archivePath ios/build/songmoney-rhythm.xcarchive \
     -exportOptionsPlist apps/game/ios/ExportOptions.plist -exportPath ios/build
   ```

5. **TestFlight upload — GATED (App Store Connect).** `fastlane/` scaffolds this;
   it needs an App Store Connect **API key (`.p8`)** (see
   `infrastructure/env/env.apple.example`). The lanes intentionally error until
   those credentials are supplied — they never fake an upload.

## StoreKit / IAP note
In-App Purchase (SPEC §10) is handled by the native **StoreKit bridge** + the
server-side verifier (the clearly-labelled `StoreProvider`/`ReceiptVerifier` seam,
SPEC §24) — NOT by this export preset. The **real** StoreKit adapter is implemented
on the GDScript side (`../scripts/store/store_bridge.gd::AppleStoreKitBridge`): it
is a coroutine storefront that drives the native `SongMoneyStoreKit` plugin,
`StoreKitBridge.create()` selects it on iOS, and `Economy.purchase()` routes real
device purchases through it (`Economy.can_purchase()` reflects it). Until the
native plugin singleton is wired it reports `is_available()==false` and never fakes
a success. See `../scripts/store/README.md` for the plugin contract and the
remaining Apple/device-gated steps (App Store Connect products, the In-App
Purchase capability, the native plugin).

For simulator testing **without** App Store Connect, attach the tracked
`songmoney-rhythm.storekit` config (this directory) to the Xcode scheme (Run →
Options → StoreKit Configuration). It enumerates the three real products at Apple
test pricing; it is a local aid only — the server is the sole authority for
balances/entitlements and never trusts a client purchase flag.

## What an agent can do vs. what is gated
- **Agent can:** keep the Godot project export-clean; maintain these templates;
  wire the (credential-free) parts of the fastlane lanes; keep the checklist current.
- **GATED (owner only):** Apple membership, certificates, provisioning profiles,
  App Store Connect app + API key, IAP product config, and the actual archive,
  export, and **TestFlight upload**. See `docs/appstore/RELEASE_CHECKLIST.md`.
