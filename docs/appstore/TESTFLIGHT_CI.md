# Shipping to TestFlight

A `macos-latest` runner (full Xcode) installs Godot + the iOS templates, exports
the Godot project to an Xcode project, archives it, **distribution-signs it in the
cloud using only an App Store Connect API key**, and uploads to TestFlight. Same
approach as the Blockle wallet. No local Xcode, no `.p12`, no provisioning profile —
Xcode mints the certificate + App Store profile on demand.

Workflow: [`.github/workflows/ios-testflight.yml`](../../.github/workflows/ios-testflight.yml).

- **App name:** song.money
- **Bundle id:** `song.money.alienbeing`
- **IAP product ids:** `song.money.alienbeing.tokens.upload.1`,
  `song.money.alienbeing.tokens.unlock.10`,
  `song.money.alienbeing.entitlement.super_upload`

## One-time Apple setup (only you can do this)

1. Apple Developer Program membership (note the **Team ID**).
2. App Store Connect → the **app record** for bundle id `song.money.alienbeing`,
   name **song.money**.
3. The **three IAP products** above (see [`LISTING.md`](./LISTING.md)).
4. An **App Store Connect API key** (Users and Access → Integrations → App Store
   Connect API, role **App Manager**). Download the `.p8` once; note the **Key ID**
   and **Issuer ID**.

That's it — no certificate or provisioning profile to make by hand; the key creates
them during the build.

## The 4 GitHub Secrets

Repo → Settings → Secrets and variables → **Actions**.

| Secret | What | Sensitive? |
|---|---|---|
| `ASC_KEY_BASE64` | the `.p8` API key, base64-encoded | **yes — set this yourself** |
| `ASC_KEY_ID` | the API key's 10-char id | no (it's the key's filename) |
| `ASC_ISSUER_ID` | the API issuer UUID | account identifier |
| `ASC_TEAM_ID` | 10-char Developer Team ID | no |

Set the private key (never commit the `.p8`; `.gitignore` blocks `*.p8`):

```sh
base64 -i ~/.appstoreconnect/private_keys/AuthKey_XXXXXXXXXX.p8 \
  | gh secret set ASC_KEY_BASE64 -R Blocklechain/song-money
```

The other three are short values — add via the web UI, or:

```sh
printf '%s' 'XXXXXXXXXX'                              | gh secret set ASC_KEY_ID   -R Blocklechain/song-money
printf '%s' 'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx'    | gh secret set ASC_ISSUER_ID -R Blocklechain/song-money
printf '%s' 'YYYYYYYYYY'                              | gh secret set ASC_TEAM_ID   -R Blocklechain/song-money
```

## Run it

- **Actions** tab → **iOS TestFlight** → **Run workflow**, or push to `main`
  touching `apps/game/**`.
- Build number = `github.run_number` (monotonic — a TestFlight requirement).
- The build appears in App Store Connect → TestFlight a few minutes after upload
  (Apple processing). Add it to a test group to invite testers.
- The job fails fast if a secret is missing — it never fakes a build or upload.

### If a step fails

| Symptom | Fix |
|---|---|
| `No profiles / authentication` at export | Confirm the 4 `ASC_*` secrets, and that the app `song.money.alienbeing` exists in that team's App Store Connect. |
| `setup-godot` can't find 4.7.2 | Set `GODOT_VERSION` in the workflow `env:` to the Godot version you ship. |
| Scheme resolution empty | The "Resolve scheme" step reads the generated project's first scheme; if the Godot target name differs, hard-set `SCHEME` in that step. |
| Upload rejected: build number reused | Trigger a fresh run (run_number increments). |

## Local fallback (Mac with full Xcode)

```sh
cp apps/game/export_presets.cfg.example apps/game/export_presets.cfg
# set application/export_project_only=true and application/app_store_team_id
mkdir -p apps/game/ios/build
godot --headless --path apps/game --export-release "iOS" ios/build/songmoney-rhythm.xcodeproj
cd apps/game/ios/build
xcodebuild -project songmoney-rhythm.xcodeproj -scheme songmoney-rhythm -configuration Release \
  -destination 'generic/platform=iOS' -archivePath app.xcarchive archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
xcodebuild -exportArchive -archivePath app.xcarchive -exportPath ipa \
  -exportOptionsPlist ../ExportOptions.plist -allowProvisioningUpdates \
  -authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_XXXXXXXXXX.p8 \
  -authenticationKeyID XXXXXXXXXX -authenticationKeyIssuerID <issuer-uuid>
xcrun altool --upload-app -f ipa/*.ipa -t ios --apiKey XXXXXXXXXX --apiIssuer <issuer-uuid>
```

## What is NOT automated (and why)

- Enrolling in the Apple Developer Program, the **app record**, the **IAP
  products**, and the **API key** — all need you signed in to Apple.
- Setting `ASC_KEY_BASE64` — it's an API private key; set it yourself so the
  credential never routes through an assistant.
- Real **on-device playtest of feel/sync** — no CI can prove it.
