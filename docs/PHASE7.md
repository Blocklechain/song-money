# Phase 7 — Production & App Store: BACKEND FOUNDATION

This note records the Phase-7 backend foundation (contracts + API skeletons +
migration `0010`) and the **cross-cutting seams** the moderation/reporting and
account/privacy build agents + the lead's integration pass must complete. It is
the FOUNDATION only — the skeletons throw honest not-implemented errors (SPEC
§27); nothing here silently mocks production behaviour.

## What landed

- **Contracts** (`packages/contracts`, additive):
  - `dto/moderation.ts` extended: `ReportKind` (adds `user`), `ReportStatus`,
    `CreateReportInput`, `CreateReportResponse`, `ReportDecision`,
    `TakedownAction`, `TakedownRequest`, `SuspensionAction`.
  - `dto/account.ts` (new): `DeletionStatus`, `AccountDeletionRequest` +
    `CreateAccountDeletionInput` + `AccountDeletionResponse`, `DataExportStatus`,
    `DataExportRequest` + `CreateDataExportInput` + `DataExportResponse`.
  - `dto/policy.ts` (new): `PolicyKind`, `PolicyVersion`, `TermsAcceptance`,
    `AcceptTermsInput`, `ConsentKind`, `PrivacyConsent`, `SetConsentInput`,
    `TermsStatusResponse`.
- **API skeletons** (`services/api/src/modules`): `reports` (→ `/reports`) and
  `account` (→ `/account`). Auto-mounted by `src/router.ts`; no registry edit.
- **Migration `0010_account_privacy.sql`** (new structure only): tables
  `policy_versions`, `terms_acceptances`, `privacy_consents`,
  `account_deletion_requests`, `data_export_requests`; `campaigns.moderation_hidden`
  column; `reports.target_type` extended with `user`; SECURITY DEFINER RPCs
  `purge_account(uuid)` and `moderation_takedown(...)`; owner-read RLS; dev
  bootstrap policy versions. Wired into `scripts/_lib.sh::apply_schema` and
  `tests/conftest.py`.

## Retention model (account deletion)

`profiles` is the parent of the append-only `token_transactions` ledger via
`ON DELETE CASCADE`, and the `prevent_mutation` trigger forbids deleting ledger
rows — so **a profile referenced by the ledger cannot be deleted**. Deletion is
therefore ANONYMIZE-IN-PLACE (a tombstone), not a row drop:

- **Erased / deleted:** `auth.users.email` (→ tombstone address), profile
  username/display (→ `deleted_<hex>`), artist display/bio (+ suspended),
  `reports.details` the user filed; and the player's personal data — the
  gameplay chain (`gameplay_sessions` cascades `score_submissions` →
  `leaderboard_entries`, `progression_awards`), progression totals, song stars,
  achievements, challenge progress, campaign participation, permanent unlocks,
  passkeys, blocks, privacy consents, data-export requests.
- **Retained (legal/financial/audit), pointing at the tombstone:**
  `token_accounts` + the `token_transactions` ledger, `purchase_transactions` /
  `purchase_entitlements`, `moderation_actions` history, `terms_acceptances`
  (consent proof).

## Cross-cutting seams / rootLevelNeeds

1. **Grace-period purge sweeper.** A scheduled job must invoke
   `purge_account(uuid)` for each `account_deletion_requests` row whose
   `grace_until` has passed and status is still `grace_period`. Follow the
   `sweep_campaign_statuses` RPC-sweeper pattern. Owner: account build agent +
   infra (job wiring). Window/cadence is config, not a constant.
2. **auth.users anonymization + login disable.** `purge_account` erases
   `auth.users.email` in-transaction; full Supabase Auth anonymization (phone,
   `raw_user_meta_data`, identities) and disabling sign-in must be done by the
   `account` module via the **Supabase Admin API** (service-role). SQL cannot
   reach all of Supabase Auth. Owner: account build agent.
3. **Terms-acceptance gate on signup + upload.** The `auth` (signup) and `songs`
   (upload) modules must block until the caller has accepted the current `terms`
   + `privacy` versions. The `account` module owns the record +
   `GET /account/terms` posture; the GATES live in `auth`/`songs`. This
   foundation did NOT edit those modules. Owner: lead integration pass.
4. **Report → moderation queue → takedown.** The `reports`/`moderation` reports
   feed an admin queue; an admin `ReportDecision` with an enforcement `action`
   calls the **`moderation_takedown(actor, type, id, action, report_id, notes)`**
   RPC for an atomic unpublish/remove (song) or hide (campaign) + immutable
   `moderation_actions` audit + report status flip. The `admin` module should
   replace its two-statement "status then audit" path (flagged in
   `admin/store.ts`) with this RPC. This foundation did NOT edit `admin`. Owner:
   moderation build agent / lead.
5. **`/reports` vs `/moderation/reports`.** Decide whether to merge the Phase-1
   and Phase-7 reporting surfaces or keep both. Owner: lead.
6. **Campaign reads must respect `moderation_hidden`.** Catalog/campaign public
   read paths must add `AND moderation_hidden = false`. Owner: campaigns build
   agent.
7. **Data-export bundle worker.** A worker assembles a user's data into an R2
   object and sets `storage_key` + a short-lived signed `download_url`. Owner:
   account build agent + chart-worker/infra.

## Verification (this foundation)

- `npm run typecheck` — all workspaces pass.
- `npm test --workspace packages/contracts` — 70 tests pass (15 new in
  `test/phase7.test.ts`).
- Migration `0010` applies cleanly after `0001`–`0009` (and re-applies
  idempotently) against a local Postgres via the dev auth shim; both RPCs were
  smoke-tested: `moderation_takedown` unpublished a song + actioned its report +
  appended one audit row atomically; `purge_account` anonymized identity,
  retained the ledger, deleted personal rows, and marked the request `purged`.
