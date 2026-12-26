# Data Model — song.money Rhythm

The normalized schema (SPEC §19). The **database/auth agent implements the SQL
migrations** in `supabase/migrations` from this document; shapes that cross the
API boundary must match `packages/contracts`.

## Conventions

- Postgres (Supabase). All ids are `uuid` PKs defaulting to `gen_random_uuid()`
  unless noted. Timestamps are `timestamptz` defaulting to `now()`; every table
  has `created_at`, and mutable tables also have `updated_at` (maintained by a
  shared trigger).
- Money/entitlement/uniqueness guarantees are **DB-level** (constraints,
  unique indexes, transactions), never app-only (SPEC §19).
- **RLS is ON for every table.** The API uses the service-role key (bypasses
  RLS) and asserts ownership in code; RLS is the backstop for any anon/auth-key
  access (e.g. public read of published songs/leaderboards). "RLS intent" below
  states the policy the schema agent writes.
- `profiles.id` equals `auth.users.id` (Supabase Auth owns credentials,
  sessions, passkeys, email verification, recovery — SPEC §14).

## Identity & artists

### `profiles`
One row per account; player + artist capabilities in one account (SPEC §14).

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | = `auth.users.id` (FK, on delete cascade) |
| `username` | citext NOT NULL | **case-insensitive unique** |
| `username_display` | text NOT NULL | original casing for display |
| `is_artist` | boolean NOT NULL default false | flips true when an artist_profile is created |
| `created_at` / `updated_at` | timestamptz | |

- **Case-insensitive username uniqueness (SPEC §14, §19):** `username` is
  `citext` with `UNIQUE`. (Equivalent fallback if `citext` is undesired: a
  `UNIQUE` index on `lower(username)`.) The display name preserves casing.
- Indexes: unique on `username`; FK index on `id`.
- RLS intent: a user may `select`/`update` only their own row; `username` is
  publicly readable for profile pages via a narrowed view.

### `artist_profiles`
| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | artist_id |
| `user_id` | uuid NOT NULL UNIQUE | FK → profiles.id (one artist profile per account) |
| `display_name` | text NOT NULL | |
| `bio` | text NULL | |
| `suspended` | boolean NOT NULL default false | moderation (SPEC §15) |
| `created_at` / `updated_at` | timestamptz | |

- RLS intent: owner read/write; public read of non-suspended profiles.

## Songs, assets, charts

### `songs`
| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `artist_id` | uuid NOT NULL | FK → artist_profiles.id |
| `title` | text NOT NULL | |
| `genre` | text NULL | |
| `status` | text NOT NULL | enum: processing, ready, published, failed, unpublished, removed |
| `duration_ms` | int NULL | set after analysis |
| `visualizer_mode` | text NOT NULL default 'bars' | enum (10 modes) |
| `visualizer_intensity` | text NOT NULL default 'standard' | enum |
| `visualizer_palette` | jsonb NOT NULL | {primary,secondary,accent,background} |
| `content_hash` | text NULL | master sha-256 (dedupe, SPEC §20) |
| `published_at` | timestamptz NULL | |
| `created_at` / `updated_at` | timestamptz | |

- Constraints: `status` CHECK against the enum; palette keys validated in app.
- Indexes: `artist_id`; partial index `where status='published'` for catalog;
  `content_hash` for dedupe.
- RLS intent: artist owns their songs; public read only when `status='published'`.

### `song_assets`
Derived + original artifacts in R2 (SPEC §17 storage).

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | asset_id |
| `song_id` | uuid NULL | FK → songs.id (null until a song is created for a presign) |
| `artist_id` | uuid NOT NULL | FK → artist_profiles.id (owner at presign time) |
| `kind` | text NOT NULL | enum: master, artwork, transcoded_audio, preview, chart |
| `storage_key` | text NOT NULL | R2 object key (private bucket) |
| `content_type` | text NOT NULL | |
| `size_bytes` | bigint NULL | |
| `content_hash` | text NULL | sha-256 |
| `uploaded` | boolean NOT NULL default false | flips true after the PUT is confirmed |
| `created_at` | timestamptz | |

- Indexes: `song_id`, `(kind)`, unique `storage_key`, `content_hash`.
- RLS intent: masters never public; derived assets served via signed/CDN URLs.

### `song_charts`
The current published chart per (song, difficulty). Note data mirrors
`packages/contracts` `Chart`.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | chart_id |
| `song_id` | uuid NOT NULL | FK → songs.id |
| `difficulty` | text NOT NULL | enum: easy, medium, hard |
| `algorithm_version` | text NOT NULL | |
| `chart_version` | int NOT NULL | monotonic per (song,difficulty) |
| `audio_duration_ms` | int NOT NULL | |
| `offset_ms` | int NOT NULL | |
| `lanes` | smallint NOT NULL default 4 | |
| `max_score` | bigint NOT NULL | |
| `note_count` | int NOT NULL | |
| `content_hash` | text NOT NULL | identity + cache key |
| `notes` | jsonb NOT NULL | `[{t_ms,lane,kind,d_ms?}]` (or stored as R2 asset for large charts) |
| `is_current` | boolean NOT NULL default true | |
| `created_at` | timestamptz | |

- Constraints: UNIQUE `(song_id, difficulty, chart_version)`; partial UNIQUE
  `(song_id, difficulty) where is_current` (exactly one current).
- Indexes: `(song_id, difficulty)`, `content_hash`.
- RLS intent: public read for published songs.

### `chart_versions`
Immutable history of every generated chart for competitive integrity (SPEC §6).
Superset archive; `song_charts` points at the current one.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `song_id` | uuid NOT NULL | FK |
| `difficulty` | text NOT NULL | |
| `chart_version` | int NOT NULL | |
| `algorithm_version` | text NOT NULL | |
| `content_hash` | text NOT NULL | |
| `created_at` | timestamptz | |

- UNIQUE `(song_id, difficulty, chart_version)`. Append-only (no update/delete).

### `song_rights_attestations`
Immutable record of the artist's rights attestation (SPEC §15; pipeline step 4).

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `song_id` | uuid NOT NULL | FK |
| `artist_id` | uuid NOT NULL | FK |
| `owns_rights` | boolean NOT NULL | must be true |
| `authorized_to_publish` | boolean NOT NULL | must be true |
| `accepts_terms` | boolean NOT NULL | must be true |
| `terms_version` | text NOT NULL | |
| `ip_address` | inet NULL | audit |
| `user_agent` | text NULL | audit |
| `created_at` | timestamptz | append-only |

## Processing pipeline

### `processing_jobs`
The durable queue (SPEC §18, §20). Claimed with `FOR UPDATE SKIP LOCKED`.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | job_id |
| `song_id` | uuid NOT NULL | FK → songs.id |
| `batch_id` | uuid NULL | FK → upload_batches.id (bulk/super-upload) |
| `state` | text NOT NULL | enum: the 15 states + `failed` |
| `attempts` | int NOT NULL default 0 | |
| `max_attempts` | int NOT NULL default 3 | |
| `failure_reason` | text NULL | enum (JobFailureReason) |
| `error_message` | text NULL | |
| `retry_eligible` | boolean NOT NULL default true | |
| `locked_by` | text NULL | worker id (lease) |
| `locked_at` | timestamptz NULL | lease time |
| `created_at` / `updated_at` | timestamptz | |

- Indexes: partial `where state not in ('published','failed')` ordered by
  `created_at` (claim scan); `batch_id`; `song_id`.
- RLS intent: no client access; service-role only.

### `processing_job_history`
Append-only transition log (auxiliary to §19; backs the DTO `history` array).

| Column | Type | Notes |
|---|---|---|
| `id` | bigint PK (identity) | |
| `job_id` | uuid NOT NULL | FK → processing_jobs.id |
| `state` | text NOT NULL | |
| `detail` | text NULL | |
| `at` | timestamptz NOT NULL default now() | |

- Index: `(job_id, at)`.

### `upload_batches`
Groups bulk/super-upload jobs (auxiliary; enables overall progress, SPEC §10).

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | batch_id |
| `artist_id` | uuid NOT NULL | FK |
| `kind` | text NOT NULL | enum: single, bulk, super_upload |
| `total` | int NOT NULL | |
| `created_at` / `updated_at` | timestamptz | |

## Campaigns (SPEC §11)

### `campaigns`
| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `artist_id` | uuid NOT NULL | FK |
| `title` | text NOT NULL | |
| `description` | text NULL | |
| `cover_asset_id` | uuid NULL | FK → song_assets.id |
| `starts_at` / `ends_at` | timestamptz | server-time activation/expiry |
| `visualizer_mode` / `visualizer_intensity` | text | campaign defaults |
| `visualizer_palette` | jsonb | |
| `featured` | boolean NOT NULL default false | **admin-curated only** |
| `moderation_hidden` | boolean NOT NULL default false | **(migration 0010)** moderation takedown flag; when true the campaign is hidden from ALL non-admin reads (public discovery, detail, campaign leaderboard, the catalog free-unlock join). Flipped only by the atomic `moderation_takedown` RPC. |
| `status` | text NOT NULL | enum: draft, scheduled, active, expired |
| `created_at` / `updated_at` | timestamptz | |

- Indexes: `artist_id`, `(status, starts_at, ends_at)`, partial `where featured`.

### `campaign_songs`
| Column | Type | Notes |
|---|---|---|
| `campaign_id` | uuid NOT NULL | FK |
| `song_id` | uuid NOT NULL | FK |
| `position` | int NOT NULL | tracklist order |
| `free_unlock` | boolean NOT NULL default false | free-unlock window override |

- PK `(campaign_id, song_id)`; UNIQUE `(campaign_id, position)`.

### `campaign_goals`
| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `campaign_id` | uuid NOT NULL | FK |
| `kind` | text NOT NULL | enum (complete_all, s_grade_any, full_combo, finish_on_hard, …) |
| `params` | jsonb NULL | goal-specific params |
| `reward_badge` | text NULL | cosmetic (noncompetitive, SPEC §11) |

### `campaign_participation`
| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `campaign_id` | uuid NOT NULL | FK |
| `user_id` | uuid NOT NULL | FK → profiles.id |
| `goal_id` | uuid NULL | FK → campaign_goals.id |
| `progress` | jsonb NOT NULL default '{}' | |
| `completed_at` | timestamptz NULL | |

- UNIQUE `(campaign_id, user_id, goal_id)`.

## Economy (SPEC §10)

### `token_accounts`
Server-authoritative balances; free vs purchased kept separate.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `user_id` | uuid NOT NULL | FK → profiles.id |
| `kind` | text NOT NULL | enum: upload, unlock |
| `free_balance` | int NOT NULL default 0 | CHECK ≥ 0 |
| `purchased_balance` | int NOT NULL default 0 | CHECK ≥ 0 |
| `updated_at` | timestamptz | |

- UNIQUE `(user_id, kind)`. Balance updates happen in the same transaction as
  the ledger insert.

### `token_transactions`
Immutable, idempotent ledger (SPEC §10).

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `user_id` | uuid NOT NULL | FK |
| `kind` | text NOT NULL | upload/unlock |
| `source` | text NOT NULL | free/purchased |
| `reason` | text NOT NULL | enum (TokenReason) |
| `delta` | int NOT NULL | signed |
| `balance_after` | int NOT NULL | CHECK ≥ 0 |
| `idempotency_key` | text NOT NULL | **UNIQUE** (exactly-once) |
| `reference_id` | uuid NULL | song_id / purchase_id |
| `created_at` | timestamptz | append-only |

- UNIQUE `idempotency_key`; index `(user_id, kind, created_at)`.

### `purchase_transactions`
Apple IAP receipts (SPEC §10; Phase 3 fills verification).

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `user_id` | uuid NOT NULL | FK |
| `platform` | text NOT NULL | 'apple' |
| `product_id` | text NOT NULL | IAP product |
| `transaction_id` | text NOT NULL | Apple transaction id — **UNIQUE** (dedupe) |
| `original_transaction_id` | text NULL | |
| `status` | text NOT NULL | enum: pending, verified, refunded, revoked |
| `raw_receipt` | jsonb NULL | |
| `created_at` / `updated_at` | timestamptz | |

- UNIQUE `transaction_id` (duplicate-purchase prevention, SPEC §19).

### `purchase_entitlements`
Durable entitlements from purchases (e.g. super-upload).

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `user_id` | uuid NOT NULL | FK |
| `entitlement` | text NOT NULL | enum: super_upload |
| `purchase_id` | uuid NOT NULL | FK → purchase_transactions.id |
| `active` | boolean NOT NULL default true | |
| `created_at` | timestamptz | |

- UNIQUE `(user_id, entitlement)` where a single grant suffices.

### `player_song_unlocks`
Permanent unlocks (SPEC §10).

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `user_id` | uuid NOT NULL | FK |
| `song_id` | uuid NOT NULL | FK |
| `source` | text NOT NULL | enum: token, free_campaign, grant |
| `created_at` | timestamptz | |

- UNIQUE `(user_id, song_id)` — replays never re-charge.

## Gameplay & competition (SPEC §16; Phase 2/4 fill logic)

### `gameplay_sessions`
| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | session id |
| `user_id` | uuid NOT NULL | FK |
| `song_id` | uuid NOT NULL | FK |
| `chart_id` | uuid NOT NULL | FK → song_charts.id (version binding) |
| `difficulty` | text NOT NULL | |
| `started_at` | timestamptz | |
| `ranked` | boolean NOT NULL default true | |
| `status` | text NOT NULL | enum: open, submitted, invalid |

### `score_submissions`
| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `session_id` | uuid NOT NULL UNIQUE | FK (one submission per session — dedupe) |
| `user_id` | uuid NOT NULL | FK |
| `song_id` / `chart_id` | uuid NOT NULL | FK |
| `score` | bigint NOT NULL | server-recomputed (SPEC §16) |
| `accuracy` | numeric(5,2) NOT NULL | |
| `max_combo` | int NOT NULL | |
| `grade` | text NOT NULL | enum D..S + perfect flag |
| `full_combo` / `perfect_play` | boolean | |
| `judgment_counts` | jsonb NOT NULL | {perfect,great,good,miss} |
| `flagged` | boolean NOT NULL default false | suspicious-score review |
| `created_at` | timestamptz | |

### `leaderboard_entries`
Best score per (user, chart) for fast ranking.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `chart_id` | uuid NOT NULL | FK |
| `song_id` | uuid NOT NULL | FK |
| `difficulty` | text NOT NULL | |
| `user_id` | uuid NOT NULL | FK |
| `best_score` | bigint NOT NULL | |
| `best_submission_id` | uuid NOT NULL | FK → score_submissions.id |
| `updated_at` | timestamptz | |

- UNIQUE `(chart_id, user_id)`; index `(chart_id, best_score desc)`.

## Progression (SPEC §9)

### `player_progression`
| Column | Type | Notes |
|---|---|---|
| `user_id` | uuid PK | FK → profiles.id |
| `xp` | bigint NOT NULL default 0 | |
| `level` | int NOT NULL default 1 | |
| `rank_tier` | text NOT NULL default 'rookie' | enum (Rookie..Legend) |
| `stars` | int NOT NULL default 0 | |
| `updated_at` | timestamptz | |

### `achievements`
| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `code` | text NOT NULL UNIQUE | stable key |
| `title` / `description` | text | |
| `category` | text | |

### `player_achievements`
| Column | Type | Notes |
|---|---|---|
| `user_id` | uuid NOT NULL | FK |
| `achievement_id` | uuid NOT NULL | FK |
| `unlocked_at` | timestamptz | |

- PK `(user_id, achievement_id)`.

## Analytics (SPEC §12)

### `analytics_events`
Raw, append-only, batched ingest.

| Column | Type | Notes |
|---|---|---|
| `id` | bigint PK (identity) | |
| `event_type` | text NOT NULL | enum (impression, page_view, preview_play, unlock, gameplay_start, completed_play, spotify_click, soundcloud_click, profile_view, …) |
| `artist_id` | uuid NULL | FK |
| `song_id` | uuid NULL | FK |
| `campaign_id` | uuid NULL | FK |
| `user_id` | uuid NULL | FK (nullable for privacy/aggregation) |
| `props` | jsonb NULL | |
| `occurred_at` | timestamptz NOT NULL | |

- Indexes: `(artist_id, occurred_at)`, `(song_id, occurred_at)`,
  `(event_type, occurred_at)`.

### `analytics_aggregates`
Pre-aggregated rollups for the dashboard (async batch, SPEC §12, §20).

| Column | Type | Notes |
|---|---|---|
| `id` | bigint PK (identity) | |
| `scope` | text NOT NULL | enum: song, campaign, artist |
| `scope_id` | uuid NOT NULL | |
| `metric` | text NOT NULL | |
| `period` | date NOT NULL | daily bucket |
| `value` | bigint NOT NULL | |

- UNIQUE `(scope, scope_id, metric, period)`.

## Discovery links & moderation (SPEC §13, §15)

### `external_links`
Public Spotify/SoundCloud links (API-free). Attached to a song or an artist.

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `owner_type` | text NOT NULL | enum: song, artist |
| `owner_id` | uuid NOT NULL | FK (polymorphic; enforced in app) |
| `provider` | text NOT NULL | enum: spotify, soundcloud |
| `kind` | text NOT NULL | enum: artist, track, album |
| `url` | text NOT NULL | normalized https, allowlisted host |
| `resource_id` | text NULL | parsed provider id |
| `enriched` | boolean NOT NULL default false | optional oEmbed succeeded |
| `created_at` | timestamptz | |

- Indexes: `(owner_type, owner_id)`.

### `reports`
| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `reporter_id` | uuid NOT NULL | FK → profiles.id |
| `target_type` | text NOT NULL | enum: song, artist, campaign, **user** (user added by migration 0010 for harassment/impersonation reports) |
| `target_id` | uuid NOT NULL | |
| `reason` | text NOT NULL | enum (copyright, inappropriate_content, spam, impersonation, other) |
| `details` | text NULL | |
| `status` | text NOT NULL default 'open' | enum: open, under_review, actioned, dismissed |
| `created_at` / `updated_at` | timestamptz | |

- Indexes: `(status, created_at)`, `(target_type, target_id)`.

### `moderation_actions`
Audit trail of admin actions (SPEC §15).

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | |
| `actor_id` | uuid NOT NULL | admin profile id |
| `action` | text NOT NULL | enum: remove_song, unpublish, suspend_artist, block_user, approve_featured, restore, dismiss_report |
| `target_type` / `target_id` | text / uuid | |
| `report_id` | uuid NULL | FK → reports.id |
| `notes` | text NULL | |
| `created_at` | timestamptz | append-only |

### `copyright_requests`
Takedown intake (SPEC §15).

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | request_id |
| `song_id` | uuid NOT NULL | FK |
| `claimant_name` | text NOT NULL | |
| `claimant_email` | text NOT NULL | |
| `claimant_organization` | text NULL | |
| `complaint_details` | text NOT NULL | |
| `sworn_statement` | boolean NOT NULL | must be true |
| `status` | text NOT NULL default 'open' | enum: open, under_review, actioned, dismissed |
| `created_at` / `updated_at` | timestamptz | |

## Account lifecycle & privacy (SPEC §14, §15; migration 0010)

### `policy_versions`
Published Terms/Privacy documents the client must show + require acceptance of.
PK `(kind, version)`; `kind ∈ {terms, privacy}`. Public-read; service-role writes.
The "current" version per kind = latest `effective_at ≤ now()`. Dev-bootstrap rows
(`2026-01-01`) are seeded idempotently.

### `terms_acceptances`
Immutable proof a user accepted a specific policy version (App-Store/legal audit).
`(user_id FK→profiles, policy_kind, policy_version FK→policy_versions)`, unique per
`(user, kind, version)`. **Retained** across account deletion (consent proof).

### `privacy_consents`
Granular consent toggles, one row per `(user_id, consent_kind ∈ {analytics,
marketing_email})`, `granted bool`. `set_updated_at` trigger. Deleted on purge.

### `account_deletion_requests`
Self-service deletion with a grace period before the irreversible purge.
`status ∈ {grace_period, purging, purged, cancelled}`, `grace_until`,
`purged_at`/`cancelled_at`. A partial unique index enforces ONE active request
per user; a partial index on `grace_until where status='grace_period'` drives the
out-of-band purge sweeper.

### `data_export_requests`
"Download my data" requests. `status ∈ {requested, processing, ready, expired,
failed}`, `storage_key` (private R2 object), `expires_at`, `error`. The bundle is
delivered as a short-lived signed URL (never public).

### RPC `purge_account(uuid)` — atomic account purge (SECURITY DEFINER, service-role)
ONE transaction: ANONYMIZES identity (`auth.users.email` → tombstone,
profile/artist display → `deleted_…`/suspended, reports.details erased), **scrubs
residual PII** (`song_rights_attestations.ip_address`/`user_agent` → null, keeping
the legal attestation) and **de-links** behavioral data (`analytics_events.user_id`
→ null), DELETES personal gameplay/progression/consents/export rows, and RETAINS
the append-only token ledger + purchases + `moderation_actions` + `terms_acceptances`
pointing at the tombstone. Marks the deletion request `purged`. The two append-only
scrub UPDATEs are permitted by a narrow transaction-local hatch in the
`prevent_mutation` guard (redefined in 0010): with `songmoney.allow_purge='on'`,
UPDATE is allowed ONLY on `song_rights_attestations` + `analytics_events` (the
token ledger + moderation audit stay immutable under any flag).

### RPC `moderation_takedown(actor, type, id, action, report_id?, notes?)` — atomic takedown (SECURITY DEFINER, service-role)
ONE transaction: the authoritative state change (`unpublish_song`/`remove_song`
→ song.status + clear published_at; `unpublish_campaign` → `campaigns.moderation_hidden=true`;
`restore` → reverse), the immutable `moderation_actions` audit row, and (when a
`report_id` is given) flipping that report to `actioned` — all commit together.
Replaces the flagged two-statement "set status then audit" pattern for the
compliance-critical path. Returns a jsonb summary (`moderation_action_id`,
`report_actioned`).

## RLS summary

| Access pattern | Policy intent |
|---|---|
| Own profile / artist profile / songs / assets | owner `select`/`insert`/`update` |
| Published songs, current charts, public artist profiles, active campaigns | public `select` (anon) |
| Leaderboards & public player profiles | public `select` via narrowed views |
| Tokens, purchases, entitlements, processing, moderation, analytics raw | **service-role only** (no anon/auth policy) |
| Reports | reporter may `insert`; only service-role reads |
| `policy_versions` | public `select`; service-role writes |
| `terms_acceptances` / `privacy_consents` / `account_deletion_requests` / `data_export_requests` | owner `select`/`insert` (+ owner `update` where applicable); purge is service-role |

The API's service-role key bypasses RLS; these policies protect any path that
uses the anon/auth key. **Note (Phase 7):** this is an API-only architecture — no
client calls PostgREST and the anon key is never shipped to a browser (see
docs/ARCHITECTURE.md "Client/server boundary & RLS posture"), so the owner
policies are a defence-in-depth backstop rather than the primary gate. The
owner-writable `songs`/`campaigns` policies were therefore left as-is in Phase 7
(documented, deliberate); they would need tightening only if a client were ever
given direct PostgREST access.
