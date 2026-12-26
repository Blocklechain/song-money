<!-- song.money Rhythm — screenshot & preview plan (Phase-7 Release build).
     Screenshots are captured from the REAL game (SPEC §3). Never mock a feature
     the app does not have. Exact pixel sizes are GATED: confirm the current App
     Store Connect requirements at submission time, as Apple changes them. -->

# App Store Screenshots & Preview — song.money Rhythm

> **DRAFT.** Capture plan + per-size shot list. All frames come from the real
> build. Pixel dimensions marked `(verify)` must be re-confirmed in App Store
> Connect at submission — Apple's required sizes change.

## Required device sizes (GATED — verify current requirements)

iPhone is primary (portrait; SPEC §4). As of the most recent App Store Connect
requirements, a single 6.9"/6.5" iPhone set can satisfy the iPhone requirement and
scale down; confirm at submission.

- [ ] **iPhone 6.9"** (e.g. 1320 × 2868 px portrait, `(verify)`) — **primary, required**
- [ ] **iPhone 6.5"** (1242 × 2688 px portrait, `(verify)`) — include if still requested
- [ ] **iPad 13"** (2064 × 2752 px portrait, `(verify)`) — only if iPad is in scope
      (current scope is iPhone-first; omit iPad unless the build ships it)
- [ ] **App Preview video** (optional; portrait, 15–30 s, captured from gameplay)
- Up to 10 screenshots per localized set; we use 6 (below).

## Shot list (portrait, in order; same 6 per required size)

1. **Discover / Home** — cinematic home: featured campaigns, new releases,
   trending. Shows the real catalog browser (SPEC §8).
2. **Four-lane gameplay, mid-combo** — notes on the four lanes, a high combo
   counter, judgment feedback, and a reactive visualizer behind the lanes
   (SPEC §4, §7). The hero shot.
3. **Results screen** — final grade (D→S + perfect-play), accuracy, max combo,
   judgment counts, personal-best comparison, artist artwork, and the
   Listen/Follow CTA (SPEC §4).
4. **Leaderboards** — global and per-song rankings with the player's position
   (SPEC §16). Use seeded demo data; do not fabricate rankings the app cannot
   produce.
5. **Song unlock / token wallet** — the unlock flow and unlock-token balance,
   establishing the IAP context honestly (SPEC §10). No price overlays that
   differ from the storefront.
6. **Artist campaign page** — campaign artwork, tracklist, goals, time remaining,
   and campaign leaderboard (SPEC §11).

## Copy overlays

- Short, honest taglines only; brand palette (electric violet / cyan / magenta on
  deep black; SPEC §3). Suggested per-shot captions:
  1. "Discover indie music" · 2. "Tap to the beat" · 3. "Chase the S-rank" ·
  4. "Climb the leaderboards" · 5. "Unlock the catalog" · 6. "Follow the artists"
- **Do not** show cryptocurrency imagery, third-party streaming-service logos, or
  any feature the app does not actually have. No Spotify/SoundCloud branding.

## Localization

- Launch locale: English (US). Localize screenshots only for locales where the
  listing is localized. *(Owner: list target locales; default is en-US only.)*

## Capture method (GATED on build + hardware)

- Capture on-device or in the iOS simulator from the real build (SPEC §23 notes
  real-hardware testing before declaring gameplay production-ready).
- Seed the demo artist/account (same one used in `REVIEW_NOTES.md`) so the
  catalog, campaign, and leaderboard frames show genuine app output.
