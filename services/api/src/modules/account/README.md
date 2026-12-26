# `account` module (Phase-7 FOUNDATION skeleton)

Account lifecycle + privacy/terms (SPEC §14, §15), mounted at `/account`. The
SERVER owns all deletion/export/terms/consent state (§27); clients only reflect.

| Method | Path | Purpose |
|---|---|---|
| POST | `/account/deletion` | request deletion (grace period begins) |
| GET | `/account/deletion` | the caller's current/latest deletion request |
| DELETE | `/account/deletion` | cancel within the grace window |
| POST | `/account/export` | request a "download my data" export |
| GET | `/account/export` | the caller's export requests |
| GET | `/account/terms` | per-policy acceptance posture |
| POST | `/account/terms` | accept current Terms / Privacy versions |
| GET | `/account/consent` | privacy-consent toggles |
| PUT | `/account/consent` | set one privacy-consent toggle |

All routes require auth. Shapes from `@songmoney/contracts`:
`CreateAccountDeletionInput`, `AccountDeletionResponse`, `DeletionStatus`,
`CreateDataExportInput`, `DataExportResponse`, `AcceptTermsInput`,
`TermsStatusResponse`, `SetConsentInput`, `PrivacyConsent`.

## Status: IMPLEMENTED (Phase-7 account/privacy)

`service.ts` (pure logic over `AccountStore`) + `store.ts` (Supabase + storage
adapter) are implemented against migration `0010` tables
(`account_deletion_requests`, `data_export_requests`, `policy_versions`,
`terms_acceptances`, `privacy_consents`) and the `purge_account(uuid)` RPC.
`config.ts` carries the deletion grace window + export link TTL as **config**
(`ACCOUNT_DELETION_GRACE_DAYS`, `ACCOUNT_DATA_EXPORT_TTL_HOURS`), not constants.

Extra exports for the cross-module terms gate (SPEC §15): `termsOutstanding` and
`assertTermsAccepted` — the single server-owned guard other modules call before
gating signup / upload.

**Tests:**
- `service.test.ts` — unit tests over an in-memory fake, including a proof that a
  purge erases PII + personal data but retains the ledger + moderation audit.
- `/tests/test_account_purge.py` — the SAME retention contract against the real
  `purge_account` RPC on a live Postgres (dev auth shim + migrations).

### Data export

`finalizeExport` assembles the user's own rows (profile, artist profile, terms,
consents, the retained token ledger, purchases, progression, unlocks) into a
single JSON bundle, stores it in the private bucket via the shared storage client
(real R2, or the labelled local-fs dev adapter), and returns a short-lived signed
download URL. It runs inline on `POST /account/export` so the download is ready
when the response returns; at larger scale this moves behind a worker
(rootLevelNeed) — the request row is the durable record either way.

## rootLevelNeeds (for the lead's integration pass)

- **Grace-period purge sweeper.** A scheduled job must call `purge_account(uuid)`
  for each `account_deletion_requests` row whose `grace_until` has passed and
  whose status is still `grace_period`. Pattern already in the repo:
  `sweep_campaign_statuses` (campaigns module) — a periodic RPC-driven sweeper.
  Config (`grace_until` window, cadence) is config, not a constant.
- **auth.users anonymization + login disable.** `purge_account` erases
  `auth.users.email` in-transaction, but full anonymization (phone,
  `raw_user_meta_data`, linked identities) and disabling sign-in must be done by
  this module via the **Supabase Admin API** (service-role) — SQL can't reach
  all of Supabase Auth. See `docs/PHASE7.md`.
- **Data-export bundle worker.** The export request is enqueued here; a worker
  (chart-worker style, or a small API job) assembles the user's rows + assets
  into an R2 object and sets `storage_key` / a short-lived signed `download_url`.
- **Terms-acceptance gate on signup/upload.** `auth` (signup) and `songs`
  (upload) must block until the caller has accepted the current `terms` +
  `privacy` versions. This module owns the record + `GET /account/terms`
  posture; the gate itself lives in those modules — documented in `docs/PHASE7.md`.
