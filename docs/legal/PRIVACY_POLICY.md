<!--
  song.money Rhythm — Privacy Policy (Phase-7 Legal/Policy build).
  DRAFT — REVIEW WITH COUNSEL BEFORE SUBMISSION OR PUBLICATION.
  Placeholders in {{double braces}} are owner-provided (SPEC §25) and must NOT
  be committed with real values. This document was written to match the app's
  ACTUAL data flows (verified against the codebase, 2026-12); it MUST stay in
  sync with docs/appstore/APP_PRIVACY.md (Apple's App Privacy nutrition label).
-->

# Privacy Policy — song.money Rhythm

> **DRAFT — review with counsel before submission.** This policy describes what
> the song.money Rhythm app and its backend services actually collect and do. It
> is kept deliberately consistent with `docs/appstore/APP_PRIVACY.md`. The legal
> entity, jurisdiction, contact addresses and hosting URLs in `{{braces}}` are
> provided by the owner before publication.

**Effective date:** `{{EFFECTIVE_DATE}}`
**Who controls your data:** `{{LEGAL_ENTITY}}` ("we", "us", "song.money Rhythm")
**Privacy contact:** `{{PRIVACY_CONTACT_EMAIL}}`
**Governing law / jurisdiction:** `{{GOVERNING_LAW}}`

---

## 1. Who we are

song.money Rhythm is a mobile rhythm game and companion artist web portal.
Independent artists upload their own original master recordings and artwork; the
service analyzes each master and generates playable rhythm-game charts; players
discover, unlock and play that music and compete on leaderboards. This policy
covers the iOS app, the artist portal website, the public leaderboards website,
and the backend services that support them.

We are the data controller for the personal data described here. You can reach
our privacy contact at `{{PRIVACY_CONTACT_EMAIL}}`.

## 2. Data we collect

We collect only what the service actually uses. The categories below are the
complete list, and each maps to a real part of the system.

**a. Account & authentication data.**
- **Email address** — to create your account, sign you in, verify your email, and
  recover your password. Authentication is handled by Supabase Auth.
- **Username** — public, unique (case-insensitive), shown on your profile and on
  leaderboards. You choose it.
- **Password** — stored only as a secure hash by our authentication provider; we
  never see or store your plaintext password.
- **Passkeys (optional)** — if you register a passkey, we store the public
  credential needed to verify future sign-ins. We never receive your device's
  private key.
- **Account type flag** — whether your account has artist capabilities enabled.
- **An internal user identifier (UUID)** that links your data together.

**b. Gameplay, progression & product-interaction data.**
- Gameplay sessions, submitted scores, accuracy, combo, grades, full-combo and
  perfect-play flags; personal bests; leaderboard entries.
- Progression: XP, level, rank tier, stars, achievements, daily/weekly challenge
  progress, and which songs you have unlocked.
- Product-interaction events (impressions, page views, previews, unlocks,
  gameplay starts/completions, repeat plays, artist/campaign profile views,
  campaign participation, and when you tap an artist's external "Listen/Follow"
  link). These events are recorded by our server and associated with your account
  so we can run the game, validate scores, and produce **aggregated** artist
  analytics.

**c. Purchase data.**
- A record of your In-App Purchases: the Apple product identifier, Apple
  transaction identifiers, purchase status (verified / refunded / revoked), and
  the signed receipt Apple returns for server-side verification.
- Your virtual-item balances and an immutable internal transaction ledger (upload
  tokens, unlock tokens, the Super-Upload entitlement).
- **We never receive or store your credit-card number, bank details, or any
  payment-instrument data.** All payment is processed by Apple through In-App
  Purchase; we only receive the result Apple reports.

**d. Artist content (only if you publish as an artist).**
- The original master audio files you upload (stored privately), plus the
  transcoded gameplay audio and previews derived from them.
- Cover artwork and song/release metadata you provide or that is extracted from
  your files.
- Public Spotify / SoundCloud links you choose to paste for discovery, and any
  profile text (display name, bio) you enter.
- **Rights-attestation records.** When you attest that you own or are authorized
  to publish a master, we record that attestation together with the terms version
  you accepted and, as legal evidence of who made the attestation, the **IP
  address and browser/user-agent string** of the request. This is used only for
  rights, anti-abuse and takedown purposes — never for advertising or tracking.

**e. Policy, consent & safety data.**
- Records that you accepted specific Terms of Service and Privacy Policy versions.
- Your privacy-consent toggles (e.g. analytics; optional marketing email).
- Content reports you file and moderation actions taken on content or accounts
  (see our UGC Guidelines).

**f. Device & calibration settings.**
- Audio-latency / visual-offset calibration and gameplay settings are stored
  **locally on your device**. We do not upload them to our servers.

## 3. What we do NOT collect or do

- **No cryptocurrency or blockchain anything.** There are no wallets, blockchain
  tokens, or crypto payments. "Tokens" in this app are ordinary in-app virtual
  items with no cash value (see §2c and the Terms).
- **No Spotify or SoundCloud credentials, OAuth, access tokens or account
  access.** Artists paste public links; we may fetch public, keyless oEmbed
  previews where available. We never log into, read private data from, or import
  playable audio from any streaming service.
- **No advertising identifiers and no cross-app/cross-site tracking.** We do not
  use ad SDKs, we do not collect the device advertising identifier (IDFA), and we
  do not share your data with data brokers or ad networks. We display no
  third-party ads.
- **No precise or coarse location** is collected. (We record an IP address only at
  the moment of a rights attestation, as described in §2d, and do not use it to
  derive or track your location.)
- **No health, contacts, messages, browsing or search-history** collection. The
  in-app catalog search is processed to return results and is not stored as a
  personal search-history profile.
- **No third-party crash/diagnostics SDK** is integrated.
- We never claim that tapping an external link caused a stream, follow, or
  purchase; artist analytics report platform-observed engagement only.

## 4. How we use data

We use the data above to:
- create and secure your account, sign you in, and recover access;
- run the game: deliver authorized songs and charts, record gameplay, and
  compute scores, progression, and achievements;
- maintain **server-authoritative** balances, entitlements, scores and
  leaderboards, and to validate gameplay against the published chart so rankings
  are fair;
- process artist uploads into playable charts and manage publishing;
- produce **aggregated** promotional analytics for artists (counts and rates,
  never a feed of individual users);
- detect and prevent cheating, fraud, and abuse, and to enforce our Terms, UGC
  Guidelines, and copyright/takedown process;
- communicate service and transactional messages, and — only if you opt in —
  optional new-release or marketing email.

The server is the sole authority for balances, tokens, scores, progression,
campaign state, analytics, leaderboards and moderation decisions. The apps only
reflect server state.

## 5. Legal bases & consent

Where `{{GOVERNING_LAW}}` requires a legal basis, we rely on: performance of our
contract with you (running the service and processing purchases), our legitimate
interests (security, anti-abuse, aggregated analytics), legal obligation
(retaining transaction and rights-attestation records), and consent (optional
marketing email and, where applicable, analytics — managed by the in-app privacy
consent toggles). You can withdraw optional consent at any time in settings.

## 6. Sharing & processors

We do not sell your personal data. We share data only with the service providers
that operate the platform, acting on our instructions:
- **Supabase** — authentication and database hosting.
- **Cloudflare R2** — storage of audio masters, transcoded audio, previews, and
  artwork.
- **Apple** — In-App Purchase processing and server-side receipt verification.
  Apple's own handling of your purchase and payment data is governed by Apple's
  privacy policy.

We may also disclose data if required by law or to respond to a valid copyright
takedown or legal process, and to protect the rights, safety, and property of our
users and the service.

## 7. Retention & deletion

You can delete your account from within the app (**Settings → Account → Delete
Account**) and on the artist portal. Deletion begins a short grace period, after
which the purge is irreversible.

When your account is purged we:
- **anonymize your identity** — your email is replaced with a non-identifying
  tombstone value, your username and artist display name/bio are cleared, and any
  artist profile is suspended;
- **delete your personal gameplay and progression data** — gameplay sessions,
  scores, leaderboard entries, progression, stars, achievements, challenge
  progress, campaign participation, song unlocks, passkeys, and your blocks and
  privacy consents;
- **retain a limited set of records we are legally required to keep** — the
  immutable purchase/transaction ledger and entitlements, moderation history, and
  proof that you accepted our policies — all pointing only at the anonymized
  tombstone, no longer at an identifiable you.

You can also request a copy of your data ("download my data") in the app, which we
assemble and deliver as a private, short-lived download link.

We retain other data for as long as your account is active or as needed to
provide the service and meet legal obligations.

## 8. Children

song.money Rhythm is not directed to children under the age required by our Terms
and the app's age rating (see `docs/appstore/AGE_RATING.md`). Because the catalog
is user-generated, the app carries an age rating consistent with moderated UGC. We
do not knowingly collect personal data from children below the applicable age. If
you believe a child has provided us personal data, contact
`{{PRIVACY_CONTACT_EMAIL}}` and we will delete it. *(Owner/counsel: confirm the
final minimum age and any COPPA / GDPR-K obligations for `{{GOVERNING_LAW}}`.)*

## 9. Security

Authentication is handled by a dedicated provider; passwords are stored only as
secure hashes. Data is encrypted in transit. Database access is constrained by
row-level security so each user can reach only their own records, and privileged
operations (balances, scores, moderation, account purge) run only through audited
server-side logic. Uploaded master recordings are stored in a private bucket and
are never publicly listable. No system is perfectly secure, but we work to protect
your data appropriately.

## 10. International transfers & your rights

Depending on `{{GOVERNING_LAW}}`, you may have rights to access, correct, export,
delete, or restrict processing of your personal data, and to object to certain
processing. The in-app account-deletion and data-export features cover the core of
these rights; for anything else, contact `{{PRIVACY_CONTACT_EMAIL}}`. If we
process data outside your region, we rely on appropriate safeguards for the
transfer. *(Owner/counsel: insert GDPR / UK GDPR / CCPA-CPRA specifics and the
supervisory-authority complaint path as applicable to `{{GOVERNING_LAW}}`.)*

## 11. Changes & contact

We will update this policy as the service changes and will revise the effective
date. Material changes may require you to re-accept the updated policy in the app.
Questions or requests: `{{PRIVACY_CONTACT_EMAIL}}`.
