# docs/appstore/ — App Store submission assets (Phase 7 skeleton)

**Status: SKELETON / PLACEHOLDERS.** Stood up by the Phase-7 OPS/LEGAL scaffold
pass. The Phase-7 **Release / App Store build agent** fills the body of each file;
the owner supplies Apple-account-specific values and performs every gated Apple
step. These documents prepare the metadata and the review story — they do NOT
constitute, fake, or substitute for a real App Store Connect submission.

## Files & ownership

| File | Owner (fills content) | Purpose |
|---|---|---|
| `LISTING.md` | Release agent | Name, subtitle, description, keywords, category, support/marketing/privacy URLs |
| `APP_PRIVACY.md` | Release agent + database/auth + payments agents | App Privacy "nutrition label" data-collection disclosure (must match `docs/legal/PRIVACY_POLICY.md`) |
| `AGE_RATING.md` | Release agent | Age-rating questionnaire answers + rationale (UGC implications) |
| `REVIEW_NOTES.md` | Release agent + moderation agent | Notes to App Review: demo account, UGC moderation story, IAP, account deletion |
| `SCREENSHOTS.md` | Release agent + design agent | Required device sizes, capture plan, copy overlays |
| `RELEASE_CHECKLIST.md` | Release agent (lead signs off) | End-to-end pre-submission gate, SPEC §21.7 acceptance |

## Hard constraints (must be reflected, do not contradict)

- Monetization is **Apple IAP only** — no crypto, no external payment (SPEC §10).
- **No Spotify/SoundCloud credentials** anywhere in the listing or review notes;
  external links are user-pasted public links + keyless oEmbed only (SPEC §13).
- UGC safety controls must be demonstrable to App Review (filtering, reporting,
  blocking, takedown, published contact) — SPEC §15, Apple Guideline 1.2.
- Account deletion must be reachable in-app and described (SPEC §14).

## Gated (owner / Apple) steps — none of these can be faked

- [ ] **GATED:** Apple Developer Program membership.
- [ ] **GATED:** App Store Connect app record created; bundle id `song.money.alienbeing`.
- [ ] **GATED:** IAP products configured (upload tokens, unlock tokens, Super-Upload
      $19.99) + a StoreKit sandbox tester.
- [ ] **GATED:** Signing/provisioning (certs, profiles) — see `apps/game/ios/README.md`.
- [ ] **GATED:** Reachable Support URL, Marketing URL, and Privacy Policy URL.
- [ ] **GATED:** Actual TestFlight upload (SPEC §21.7). Build everything up to the
      upload; the upload itself is the owner's Apple step.
