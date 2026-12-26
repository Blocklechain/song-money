# apps/game/ios/fastlane/ — TestFlight automation scaffold (Phase 7)

**Status: SCAFFOLD.** Owner: Phase-7 **iOS Release agent** (+ the project owner's
Apple account for every gated step). `Fastfile` + `Appfile` are templates with
placeholder values and guard-railed lanes — they do **not** perform a real
signing or upload and will error out telling you which gated step is missing.

## Files
| File | What | Fill |
|---|---|---|
| `Appfile` | app id + Apple account identifiers | `__FILL_ME__` / env vars (GATED) |
| `Fastfile` | `testflight_upload`, `signing` lanes (stubbed) | iOS Release agent, after Apple creds (GATED) |

## Prerequisites (GATED — cannot be done by an agent)
- Apple Developer Program membership + App Store Connect app (`song.money.alienbeing`).
- App Store Connect **API key** (`.p8`) for `app_store_connect_api_key`, provided
  via env (`APPLE_KEY_ID`, `APPLE_ISSUER_ID`, `APPLE_PRIVATE_KEY_PATH`) — see
  `infrastructure/env/env.apple.example`. The `.p8` is **never committed**
  (`.gitignore` blocks `*.p8`).
- `fastlane` installed on the build machine (not vendored here).

## Secrets policy
No Team IDs, Apple IDs, passwords, API keys, or profiles are committed. Provide
them through the environment or a non-committed local override.

See [`../README.md`](../README.md) for the full gated signing → TestFlight line.
