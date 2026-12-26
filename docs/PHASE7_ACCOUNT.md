# Phase-7 — Account Lifecycle & Privacy (SPEC §14, §15, §19)

Scope delivered by the account/privacy build agent. The SERVER is the sole
authority over deletion / export / terms / consent state (SPEC §27); clients
only reflect it.

## What shipped

**API — `services/api/src/modules/account`** (mounted at `/account`):

| Method | Path | Purpose |
|---|---|---|
| POST | `/account/deletion` | request deletion — username confirmation; opens the grace window |
| GET | `/account/deletion` | the caller's current/latest request |
| DELETE | `/account/deletion` | cancel within the grace window |
| POST | `/account/export` | "download my data" — assembles + stores the bundle, returns a signed URL |
| GET | `/account/export` | the caller's export requests |
| GET | `/account/terms` | per-policy acceptance posture (re-prompt on version bump) |
| POST | `/account/terms` | accept current Terms / Privacy versions |
| GET | `/account/consent` | privacy-consent toggles |
| PUT | `/account/consent` | set one consent toggle |

- Retention: deletion ANONYMIZES PII in place (tombstone profile) + deletes
  personal gameplay/progression data, and RETAINS the append-only token ledger,
  purchases, moderation history and the terms-acceptance proof. This is the
  transactional `purge_account(uuid)` RPC (migration 0010); the module invokes
  it after the grace window.
- Config, not constants: `ACCOUNT_DELETION_GRACE_DAYS` (default 30),
  `ACCOUNT_DATA_EXPORT_TTL_HOURS` (default 24) — see `.env.example`.
- Cross-module terms guard exported from the module:
  `assertTermsAccepted(store, userId)` / `termsOutstanding(store, userId)`.

**Email verification + password recovery** are already production-ready in the
`auth` module (Supabase Auth / GoTrue `generateLink` for recovery + verification;
no custom crypto, passkeys already present). In the labelled `memory` dev adapter
they return a `dev_action_link` so flows are testable without SMTP (SPEC §24).

**Artist portal — `apps/artist-portal/src/app/account/`**: a self-contained
Account & privacy screen (terms acceptance, consent toggles, data export with the
signed download link, and deletion with a grace-window + username confirmation
and honest "erased vs retained" copy). Driven by an injected `AccountGateway`
(the gateway-interface test seam).

**Game — `apps/game/scenes/settings/account_settings.{gd,tscn}`** +
`apps/game/scripts/net/account_api.gd`: a standalone in-game Account & Privacy
settings screen (runs standalone, emits `closed`, like the other settings
sub-screens) over the account API. Account actions are REFUSED in
OFFLINE/FIXTURE mode (never silently faked), mirroring `validate_purchase`.

## Verification

- `services/api`: `vitest run` — full suite green; `src/modules/account/service.test.ts`
  (10 tests) includes the purge PII-vs-ledger retention proof against the fake store.
- `tests/test_account_purge.py` (2 tests) — the same retention contract against the
  REAL `purge_account` RPC on a live Postgres.
- `apps/artist-portal`: `tsc --noEmit` + `next build` green; `src/app/account/account.test.tsx`
  (5 render tests).
- `apps/game`: headless runner green; `scripts/settings/account_api_test.gd` (6 tests).

## rootLevelNeeds (for the lead's integration pass)

Each is a seam this module OWNS one side of; the other side lives outside the
assigned folders and must NOT be faked here.

1. **Grace-period purge sweeper.** A scheduled job must call `purge_account(uuid)`
   for each `account_deletion_requests` row whose `grace_until` has passed and
   whose status is still `grace_period`, then run the Supabase-Admin anonymization
   in step 2. Pattern already in the repo: the campaigns `sweep_campaign_statuses`
   periodic RPC-driven sweeper. Cadence is config.

2. **`auth.users` anonymization + login disable (Supabase Admin API).**
   `purge_account` erases `auth.users.email` in-transaction, but full
   anonymization (phone, `raw_user_meta_data`, linked identities) and disabling
   sign-in can only be done via the service-role Admin API (SQL can't reach all of
   GoTrue). The `auth` backend already wraps the admin client — add an
   `anonymizeUser(userId)` there and have the sweeper call it right after the RPC.

3. **Data-export bundle worker (optional scale-out).** Export assembly runs inline
   today (`finalizeExport`). At volume, move it behind a worker (chart-worker
   style) that reads the `requested` row, builds + stores the bundle, and flips it
   to `ready`. The request row + storage layout already support this.

4. **Terms-acceptance gate on signup + first upload (SPEC §15).** This module owns
   the record + posture + the `assertTermsAccepted` guard. The gates themselves
   live elsewhere:
   - `auth` signup: surface `GET /account/terms` right after signup so the client
     must accept before proceeding (the account already exists; acceptance is the
     next step).
   - `songs` upload (another agent's folder): call `assertTermsAccepted(store, userId)`
     before accepting an upload. Import it from `modules/account/service.js`.

5. **One deletion path.** The legacy `DELETE /auth/me` hard-delete predates this
   module and conflicts with the grace-period + anonymize model (it tries to drop
   the profile, which the append-only ledger forbids once the user has ledger
   rows). Route all deletion UX to `POST /account/deletion`; the lead should
   deprecate/remove `DELETE /auth/me` (auth module) in the integration pass.

6. **Settings-hub + nav wiring (clients).**
   - Game: add the Account & Privacy screen to the Settings hub / GameFlow
     (lead-owned `settings_hub.gd` / `game_flow.gd`), preloading
     `res://scenes/settings/account_settings.tscn`.
   - Portal: add a nav entry for `/account` in `src/components/nav.ts` (shared
     scaffold, not edited here). Suggested:
     `{ href: "/account", label: "Account", description: "Terms, privacy, data export, and account deletion (SPEC §14, §15).", glyph: "⚙", owner: "auth/upload" }`.

7. **Campaigns/songs owned by a deleting artist (policy decision).** `purge_account`
   anonymizes the artist profile (display name cleared, `suspended = true`) but
   does NOT unpublish the artist's songs or campaigns — a published catalog is
   business content, not personal data, and other players may have unlocked it.
   Confirm with product whether a deleting artist's songs should be unpublished
   (a `moderation_takedown`-style sweep over `songs`/`campaigns`) and, if so, wire
   it into the sweeper (step 1). Flagged, not assumed.
