<!-- song.money Rhythm — App Store listing copy (Phase-7 Release assets build).
     {{braces}} = owner/Apple-provided. All copy below is honest about what the
     app does: no crypto, no claim of a Spotify/SoundCloud partnership. Confirm
     character limits in App Store Connect at submission (limits noted inline). -->

# App Store Listing — song.money Rhythm

> **DRAFT.** Copy is ready to paste; `{{braces}}` are owner/Apple values and
> `(GATED)` items depend on the owner's Apple account and hosted URLs.

| Field | Value |
|---|---|
| App name (≤30) | `song.money Rhythm` (17 chars) |
| Subtitle (≤30) | `Play indie music. Compete.` (26 chars) |
| Bundle ID | `money.song.rhythm` |
| SKU | `{{APP_SKU}}` |
| Primary category | Games › Music |
| Secondary category | Games › Arcade |
| Price | Free (with In-App Purchases — SPEC §10) |
| Support URL | `{{SUPPORT_URL}}` (GATED: must be reachable) |
| Marketing URL | `{{MARKETING_URL}}` |
| Privacy Policy URL | `{{PRIVACY_POLICY_URL}}` (GATED; must serve `docs/legal/PRIVACY_POLICY.md`) |

## Promotional text (≤170 chars)

> Fresh tracks from independent artists, auto-charted into a fast four-lane
> rhythm game. Discover music, chase S-ranks, and climb the leaderboards.

## Description

**song.money Rhythm turns independent music into a game you play.**

Every song in song.money Rhythm is an original master uploaded by the artist who
made it. Our engine listens to each track and builds three playable
difficulties — Easy, Medium, and Hard — so you get a rhythm game that actually
fits the music. Tap along four lanes, keep your combo alive, and discover your
next favorite artist while you play.

- **Real indie catalog.** Fresh tracks from independent artists, not the same old
  licensed hits.
- **Auto-generated charts.** Every track is analyzed and charted on three
  difficulties — no manual note-charting, no filler.
- **Feel the music.** Ten reactive visualizers pulse to the bass, mids, and beat,
  chosen and colored by each artist.
- **Compete for real.** Scores are validated on our servers against the exact
  published chart, so global and per-song leaderboards mean something.
- **Progress that rewards skill.** Earn XP, climb rank tiers, collect stars and
  achievements, and chase full-combo and perfect-play milestones.
- **Discover and follow.** Found an artist you love? Jump to their official
  Spotify or SoundCloud to listen and follow.

No ads. No gambling, no loot boxes, no pay-to-win. Optional In-App Purchases let
players unlock extra songs and let artists publish and promote their music.

## Keywords (≤100 chars, comma-separated)

`rhythm,music game,indie,beat,tap,rhythm game,leaderboard,arcade,combo,discover,artists,visualizer`

## What's New (per-version release notes)

> Initial release. `{{VERSION}}` — the first song.money Rhythm: four-lane
> gameplay, auto-charted indie catalog, ten visualizers, and competitive
> leaderboards.

## In-App Purchases (App Store display name + description)

These must match the products created in App Store Connect and the identifiers in
`infrastructure/env/env.apple.example` (`IAP_PRODUCT_UPLOAD_TOKEN_1`,
`IAP_PRODUCT_UNLOCK_TOKENS_10`, `IAP_PRODUCT_SUPER_UPLOAD`). Storefront prices are
set by the owner in App Store Connect; the amounts below are the SPEC §10 design.

| Display name | Type | Reference price | Description |
|---|---|---|---|
| Unlock Tokens (×10) | Consumable | $1.00 | 10 tokens to permanently unlock songs. One token unlocks one song forever. |
| Upload Token | Consumable | $1.00 | 1 token for artists to publish a song. A token is used only when a song successfully publishes. |
| Super Upload | Non-Consumable | $19.99 | One-time entitlement for artists to bulk-upload and publish a whole catalog. |

> NO cryptocurrency, NO external payment, NO cash payout. Apple In-App Purchase is
> the only monetization path (SPEC §10). Do not reference Spotify/SoundCloud as a
> partner anywhere in the listing — they appear only as artist-pasted discovery
> links (SPEC §13).
