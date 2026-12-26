<!-- song.money Rhythm — App Store "App Privacy" nutrition label (Phase-7 build).
     EVERY "Collected: Yes" below is backed by a real data flow verified in the
     codebase (2026-12) and mirrored in docs/legal/PRIVACY_POLICY.md §2. Rows for
     data types the app does NOT collect are listed under "Not collected" so the
     questionnaire answers are auditable. Apple's taxonomy terms are used.
     Cross-checks (file:line) are listed at the bottom. -->

# App Privacy (data-collection disclosure) — song.money Rhythm

> **DRAFT.** This maps the app's real data collection to Apple's App Store Connect
> "App Privacy" questionnaire (Collected? Linked to the user? Used for tracking?
> Purpose). It must stay identical in substance to
> `docs/legal/PRIVACY_POLICY.md §2`. **No data is used for tracking** (as Apple
> defines it) and the app uses **no ad SDKs and collects no advertising
> identifier**, so App Tracking Transparency is not triggered.

## Data the app DOES collect

| Apple category → type | Collected | Linked to user | Tracking | Purpose(s) | Backed by |
|---|---|---|---|---|---|
| **Contact Info → Email Address** | Yes | Yes | No | App Functionality (account, sign-in, verification, password recovery) | Supabase Auth (`auth.users`); account/auth modules |
| **Identifiers → User ID** | Yes | Yes | No | App Functionality (your account, leaderboards) | `profiles.id` (UUID) + `username` |
| **Purchases → Purchase History** | Yes | Yes | No | App Functionality (tokens, unlocks, entitlements, refund/revocation handling) | `purchase_transactions`, `purchase_entitlements`, `token_transactions` |
| **User Content → Audio Data** | Yes (artists only) | Yes | No | App Functionality (uploaded master → gameplay audio, previews, charts) | `song_assets`, R2 storage; `songs` |
| **User Content → Photos or Videos** | Yes (artists only) | Yes | No | App Functionality (cover artwork) | `song_assets` (artwork) |
| **User Content → Other User Content** | Yes | Yes | No | App Functionality (song/release metadata, artist display name & bio, pasted Spotify/SoundCloud links, free-text in content reports) | `songs`, `artist_profiles`, `external_links`, `reports.details` |
| **Usage Data → Product Interaction** | Yes | Yes | No | App Functionality + Analytics (aggregated artist analytics; gameplay/progression; score validation) | `analytics_events`, `gameplay_sessions`, `score_submissions`, progression tables |
| **Other Data → IP address & user-agent (rights-attestation audit)** | Yes (artists only, at attest time) | Yes | No | App Functionality + Fraud Prevention (legal evidence of who attested ownership before publishing) | `song_rights_attestations.ip_address` / `.user_agent` |

**Notes for the questionnaire:**
- **Tracking = No** for every row: no data is shared with third parties for
  advertising or combined with other companies' data to track you.
- **Email** is collected by our authentication provider (Supabase Auth), not stored
  in the app's `profiles` table.
- **Product Interaction** events carry the acting `user_id` (so they are "Linked"),
  but artist-facing analytics are aggregated counts only — never a per-user feed.
- **IP address / user-agent**: Apple has no dedicated "IP address" type. We disclose
  it under **Other Data** because it is collected narrowly — only at the moment an
  artist submits a rights attestation — for legal evidence and anti-abuse, not for
  analytics, advertising, or location. *(Owner/counsel: confirm whether you prefer
  to disclose this under "Identifiers"; either is defensible, but the disclosure
  itself is required.)*

## Data the app does NOT collect (answer "No" / do not select)

- **Financial Info → Payment Info / Card:** No. Apple processes all payments; we
  receive only Apple's verification result and transaction identifiers.
- **Location → Precise or Coarse:** No. (The attestation IP above is not used for
  location.)
- **Health & Fitness, Sensitive Info, Contacts, Browsing History, Search History:**
  No.
- **Identifiers → Device ID / Advertising Identifier (IDFA):** No. No ad SDKs.
- **Usage Data → Advertising Data:** No. No ads.
- **Diagnostics → Crash/Performance (third-party SDK):** No third-party analytics
  or crash SDK is integrated.
- **Cryptocurrency / wallet data:** None — there is no blockchain anywhere.
- **Spotify / SoundCloud credentials, OAuth, or account data:** None — external
  links are user-pasted public URLs plus keyless oEmbed (SPEC §13).

## Account deletion (Apple requires this for apps with account creation)

In-app account deletion exists and is reachable (**Settings → Account → Delete
Account**), backed by `account_deletion_requests` + the `purge_account()` RPC
(migration 0010): the purge anonymizes identity, deletes personal gameplay and
progression data, and retains only legally-required records (purchase ledger,
entitlements, moderation history, policy-acceptance proof) against an anonymized
tombstone. A "download my data" export is also offered. See PRIVACY_POLICY.md §7.

## Codebase cross-check (verified 2026-12)

- Email/username/passkey/user-id: `supabase/migrations/0001_init.sql` (`profiles`),
  Supabase Auth (`auth.users`), `webauthn_credentials`.
- Purchases: `supabase/migrations/0001_init.sql` (`purchase_transactions`,
  `purchase_entitlements`), `token_transactions`; `services/api/src/modules/iap/*`.
- User content: `song_assets`, `songs`, `artist_profiles`, `external_links`.
- Product interaction / analytics: `analytics_events`, `gameplay_sessions`,
  `score_submissions`; `packages/contracts/src/analytics.ts`.
- Rights-attestation IP + user-agent: `song_rights_attestations`
  (`supabase/migrations/0001_init.sql`) written by
  `services/api/src/modules/songs/repo.ts` (`ip_address`, `user_agent`).
- No ad/analytics/crash SDK, no device/advertising identifier, no location:
  confirmed by searching `services/api/src`, `apps`, `packages/contracts/src`,
  `supabase/migrations` for `idfa`/`advertising`/`device_id`/`geolocation`/
  `sentry`/`firebase` (no matches in app source).
