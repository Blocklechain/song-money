<!-- song.money Rhythm — App Review notes (Phase-7 Release build).
     Becomes "App Review Information" + "Notes" in App Store Connect. NEVER put
     real credentials here; the demo-account password is entered in App Store
     Connect only. Content verified against the codebase (2026-12). -->

# App Review Notes — song.money Rhythm

> **DRAFT.** These notes let an Apple reviewer exercise every gated feature.
> `{{braces}}` are owner-provided at submission. The demo password is entered
> directly in App Store Connect and is never committed.

## Demo account (GATED — provided at submission, not committed)

- Demo username: `{{REVIEW_DEMO_USERNAME}}`
- Demo password: **entered in App Store Connect's App Review Information only (not in git)**
- This single account has **both player and artist capabilities** (one account,
  two capabilities — the app does not run separate systems). Please seed it before
  submission with: a published song the reviewer can play, some unlock tokens, at
  least one song still locked (to test unlock), and one active campaign.
- Artist portal (for the artist/upload/campaign flows): `{{ARTIST_PORTAL_URL}}`

## What the app is

A rhythm game whose entire catalog is **original music uploaded by the artists
themselves**. The app analyzes each uploaded master and auto-generates three
playable difficulties; players discover, unlock, and play songs and compete on
leaderboards. No cryptocurrency, no blockchain, no ads.

## In-App Purchases

All purchases use Apple In-App Purchase; there is no external payment path and no
cash payout. Products (match App Store Connect + `infrastructure/env/env.apple.example`):

| Product | Type | Grants |
|---|---|---|
| Unlock Tokens (×10) | Consumable | 10 unlock tokens; 1 permanently unlocks a song |
| Upload Token | Consumable | 1 artist publish token |
| Super Upload ($19.99) | Non-consumable | one-time bulk-publish entitlement |

- Balances and entitlements are **server-authoritative**; the server verifies each
  receipt with Apple and de-duplicates by transaction id. A client "success" flag
  is never trusted.
- An upload token is consumed **only when a song successfully reaches the published
  state** — failed processing does not permanently consume it.
- New accounts get a one-time free grant (unlock/upload tokens), tracked separately
  from purchased credits.
- **Review is exercised with StoreKit sandbox.** Please use a sandbox tester; the
  backend accepts sandbox receipts in the review environment.

## UGC moderation story (Guideline 1.2)

The catalog is user-generated, and the app ships the full 1.2 control set:
- **Rights attestation on upload** — artists must attest ownership/authorization
  and accept terms before a song can publish; the attestation (plus the request IP
  and user-agent) is recorded as evidence.
- **Report** — any song, artist, campaign, or user can be reported in-app with a
  reason; reports enter a moderation queue.
- **Block** — users can block abusive users, hiding their content/interactions.
- **Admin action** — administrators can unpublish/remove songs, hide campaigns,
  suspend artists, and restore content removed in error; every action writes an
  immutable audit record (the state change and audit commit in one transaction).
- **Zero tolerance + 24-hour target** — stated in the EULA and UGC Guidelines; we
  aim to act on reported objectionable content within 24 hours.
- **Published contact** — abuse and copyright/takedown contacts are published in
  the UGC Guidelines (`{{ABUSE_CONTACT_EMAIL}}`, `{{COPYRIGHT_AGENT_ADDRESS}}`).

To test: open any song's overflow menu → Report; open a user/artist → Block;
the admin console is on the artist portal backend (admin-only — demo admin access
can be provided on request).

## Account deletion (Guideline 5.1.1(v))

In-app deletion is reachable at **Settings → Account → Delete Account**. It starts
a short grace period, then irreversibly anonymizes the identity and deletes
personal gameplay/progression data, retaining only legally-required records
(purchase ledger, moderation history, policy-acceptance proof) against an
anonymized tombstone. A "download my data" export is also available.

## External links (Spotify / SoundCloud)

Spotify/SoundCloud appear **only as artist-pasted public discovery links** (plus
keyless public oEmbed previews where available). The app uses **no** Spotify or
SoundCloud API, OAuth, or credentials, and **never** imports, extracts, or plays
streaming audio. All playable audio is the artist's own uploaded master. Tapping a
link opens that service's own public page/app for discovery; no general web
browser is embedded.

## Competitive integrity

Leaderboard scores are **recomputed and validated on the server** against the
exact published, versioned chart; impossible timing and duplicate submissions are
rejected. The app does not claim gameplay is fully cheat-proof, but client scores
are never trusted as authoritative.

## No crypto / no external payment

There is no cryptocurrency, wallet, or blockchain anywhere in the app, and no
payment method other than Apple In-App Purchase.
