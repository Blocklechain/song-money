# Shipping to TestFlight

Two ways to get a build onto TestFlight. **CI is the recommended path** — it needs
no Mac with Xcode and never exposes your Apple credentials to anyone; they live only
as encrypted GitHub Secrets. The manual path at the bottom is the fallback for when
you have a Mac with full Xcode and want to drive it by hand.

Everything here stops at the line where **your** Apple Developer account is required.
The build never fakes a signed binary or an upload.

---

## Path A — GitHub Actions → TestFlight (recommended)

Workflow: [`.github/workflows/ios-testflight.yml`](../../.github/workflows/ios-testflight.yml).
A `macos-15` runner (full Xcode) installs Godot + the iOS templates, imports your
signing assets, exports a **signed** `.ipa`, and uploads it to TestFlight via fastlane.

### One-time Apple setup (only you can do this)

1. **Apple Developer Program** — enroll ($99/yr). Note your **Team ID** (10 chars,
   App Store Connect → Membership).
2. **App record** — App Store Connect → Apps → **+** → New App. Bundle ID
   **`song.money.alienbeing`**, name **song.money**. (Register the bundle ID in
   the Developer portal → Identifiers first if it isn't listed.)
3. **IAP products** — create the three consumables/non-consumable from
   [`LISTING.md`](./LISTING.md):
   - `song.money.alienbeing.tokens.upload.1` — $1.00, consumable
   - `song.money.alienbeing.tokens.unlock.10` — $1.00, consumable
   - `song.money.alienbeing.entitlement.super_upload` — $19.99, non-consumable
4. **Distribution certificate** — Developer portal → Certificates → **Apple
   Distribution**. Download it, open in Keychain Access, then **export the cert +
   private key as a `.p12`** (set a password — you'll store it as a secret).
5. **Provisioning profile** — Developer portal → Profiles → **App Store** →
   app id `song.money.alienbeing` → the distribution cert above. Download the
   `.mobileprovision`.
6. **App Store Connect API key** — Users and Access → **Integrations** → App Store
   Connect API → **+**. Role **App Manager**. Download the `.p8` **once** (Apple
   shows it a single time). Note the **Key ID** and the **Issuer ID**.

### GitHub Secrets to add

Repo → Settings → Secrets and variables → **Actions** → New repository secret.

| Secret | What it is | How to produce it |
|---|---|---|
| `APPLE_TEAM_ID` | 10-char Team ID | copy from App Store Connect → Membership |
| `APPLE_KEY_ID` | API key id (10 chars) | shown when you created the key |
| `APPLE_ISSUER_ID` | API issuer UUID | top of the Integrations → API keys page |
| `APPLE_API_KEY_P8_BASE64` | the `.p8`, base64 | `base64 -i AuthKey_XXXXXXXXXX.p8 \| pbcopy` |
| `BUILD_CERTIFICATE_P12_BASE64` | the distribution `.p12`, base64 | `base64 -i Distribution.p12 \| pbcopy` |
| `BUILD_CERTIFICATE_PASSWORD` | password you set on the `.p12` | — |
| `PROVISIONING_PROFILE_BASE64` | the `.mobileprovision`, base64 | `base64 -i money_song_rhythm.mobileprovision \| pbcopy` |

> On macOS, `base64 -i FILE | pbcopy` puts the encoded value straight on your
> clipboard — paste it as the secret value. None of these files are ever committed
> (`.gitignore` blocks `*.p8 *.p12 *.mobileprovision`).

### Run it

- **Actions** tab → **iOS → TestFlight** → **Run workflow** (optionally type release
  notes for testers), **or** push a tag: `git tag v1.0.0 && git push origin v1.0.0`.
- The job fails fast with a clear message if any secret is missing — it never
  pretends to upload.
- Each run uses `github.run_number` as the build number (CFBundleVersion), so build
  numbers always increase — a hard TestFlight requirement.
- After upload, the build appears in App Store Connect → TestFlight within a few
  minutes (Apple processing). Add it to a test group to invite testers.

### If a step fails

| Symptom | Fix |
|---|---|
| `No profiles for 'song.money.alienbeing' were found` / codesign identity mismatch | Your cert is the legacy type — set `SIGN_IDENTITY: "iPhone Distribution"` in the workflow `env:`. |
| `scheme songmoney-rhythm not found` | Change `SCHEME` in the workflow `env:` to match the target name Godot generated (open the generated `.xcodeproj` once, or check `ios/build/`). |
| `setup-godot` can't find version 4.7.2 | Set `GODOT_VERSION` in the workflow `env:` to the Godot version you actually ship. |
| Upload rejected: build number already used | Shouldn't happen (run_number is monotonic); if you re-ran an old run, trigger a fresh run. |

---

## Path B — manual, on a Mac with full Xcode (fallback)

Prereqs: **full Xcode** (not just Command Line Tools — `xcode-select -p` must point
into `Xcode.app`), the Godot 4.7.2 **iOS export templates** installed, and the same
Apple assets as above installed in your Keychain / `~/Library/MobileDevice/Provisioning Profiles/`.

```sh
# 1. Fill signing values (Team ID + release provisioning profile UUID)
cp apps/game/export_presets.cfg.example apps/game/export_presets.cfg
#    edit apps/game/export_presets.cfg — set:
#      application/app_store_team_id, application/provisioning_profile_uuid_release

# 2. Export a signed .ipa (Godot invokes xcodebuild archive under the hood)
mkdir -p apps/game/ios/build
godot --headless --path apps/game \
  --export-release "iOS" ios/build/songmoney-rhythm.ipa

# 3. Upload to TestFlight (needs the App Store Connect API key)
export APPLE_KEY_ID=XXXXXXXXXX
export APPLE_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
export APPLE_PRIVATE_KEY_PATH="$HOME/keys/AuthKey_XXXXXXXXXX.p8"
cd apps/game/ios && fastlane ios testflight_upload
```

If Godot's one-step `.ipa` export has trouble on your setup, export the Xcode
*project* instead (`… --export-release "iOS" ios/build/songmoney-rhythm.xcodeproj`)
and archive it yourself — see [`../../apps/game/ios/README.md`](../../apps/game/ios/README.md)
step 4 for the `xcodebuild archive` + `-exportArchive` commands.

---

## What is NOT automated (and why)

- **Enrolling in the Apple Developer Program**, creating the **app record**, the
  **IAP products**, the **certificate**, the **provisioning profile**, and the
  **API key** — all require signing in as you. No agent can or should do these.
- **The server-side IAP keys** (`infrastructure/env/env.apple.example`) are a
  separate concern from the build: they let the API *verify* purchases. Configure
  them in the API's secret store before real purchases work in TestFlight.
- Real **on-device playtest of feel/sync** — the one thing no CI can prove.
