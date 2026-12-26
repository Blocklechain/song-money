<!-- song.money Rhythm — Age Rating questionnaire record (Phase-7 Release build).
     Apple moved to the current age-rating system (13+/16+/18+ bands with
     capability questions) in 2025-26; the exact label Apple computes is recorded
     only after you answer in App Store Connect. Record the answers + rationale
     here so the decision is auditable and consistent with the UGC controls. -->

# Age Rating — song.money Rhythm

> **DRAFT.** These are the recommended answers to Apple's age-rating
> questionnaire with the rationale for each, cross-checked against what the app
> actually does. The resulting numeric rating is computed by App Store Connect
> after the answers are entered (GATED on the owner's submission).

## Key consideration: user-generated content

The catalog is **artist-uploaded music + artwork (UGC)**. Apple's questionnaire
asks whether the app contains UGC and how it is moderated; UGC raises the minimum
age band unless robust moderation is in place. We answer **Yes, with moderation**,
and point to the controls documented in `docs/legal/UGC_GUIDELINES.md` and the
review story in `docs/appstore/REVIEW_NOTES.md` (report, block, remove/suspend,
takedown, zero-tolerance policy, 24-hour target).

## Questionnaire answers (record each with rationale)

| Category | Answer | Rationale |
|---|---|---|
| Cartoon or Fantasy Violence | None | No violence in gameplay (four-lane tapping). |
| Realistic Violence / Prolonged Graphic Violence | None | None. |
| Sexual Content or Nudity | None in app; prohibited in UGC | App ships none; UGC guidelines prohibit it and it is moderated. |
| Profanity or Crude Humor | None in app; possible in UGC lyrics | App ships none; user-uploaded lyrics could contain it — moderated, and drives the UGC answer. |
| Horror / Fear Themes | None | None. |
| Mature / Suggestive Themes | None in app; possible in UGC | App ships none; UGC-driven, moderated. |
| Alcohol, Tobacco, or Drug Use or References | None in app; possible in UGC | App ships none; UGC-driven, moderated. |
| Simulated Gambling / Gambling | None | No loot boxes, no wagering, no simulated gambling (SPEC §9). |
| Contests | None | No sweepstakes/contests; leaderboards are skill rankings, not prizes. |
| Medical/Treatment Information | None | None. |
| **User-Generated Content** | **Yes — moderated** | Artist-uploaded audio/artwork; report + block + admin removal/suspension + takedown; zero tolerance; 24h target (UGC Guidelines). |
| **Unrestricted Web Access** | **No** | The app does not embed an open in-app browser. External Spotify/SoundCloud links open specific public pages/apps; there is no general web browsing surface. |
| In-App Purchases | Yes | Apple IAP only; disclosed in listing + review notes (SPEC §10). |
| Messaging / User interaction | Limited | No private messaging; public usernames on leaderboards + public reporting/blocking. |

## Expected / target rating

Because the app itself contains no mature content but hosts **moderated UGC**, the
expected band is Apple's **teen tier (approximately 12+/13+)**, consistent with
comparable music/UGC games. *(The exact rating is whatever App Store Connect
computes from the answers above — record it here after entry. If Apple's "UGC"
or "Unrestricted Web Access" handling pushes it higher at submission time, record
the actual result rather than overriding it.)*

## Owner/GATED

- [ ] **GATED:** enter these answers in App Store Connect and record the computed
      rating back into this file.
- [ ] Confirm the minimum age here matches the eligibility age in
      `docs/legal/TERMS_OF_SERVICE.md §1` and the children's section of
      `docs/legal/PRIVACY_POLICY.md §8`.
