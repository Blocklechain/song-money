-- =============================================================================
-- song.money Rhythm — 0001_init.sql
-- Phase 1 database foundation (SPEC §19, DATA_MODEL.md).
--
-- Target: Supabase Postgres (which provides the `auth` schema, `auth.uid()`,
-- `auth.jwt()`, and the `anon` / `authenticated` / `service_role` roles). The
-- API runs with the service-role key (BYPASSRLS) and asserts ownership in code;
-- the RLS policies here (0002_rls.sql) are the backstop for any anon/auth-key
-- access from the public websites (SPEC §17, ASSUMPTIONS.md).
--
-- Every statement is IDEMPOTENT (safe to re-run): CREATE ... IF NOT EXISTS,
-- CREATE OR REPLACE, and DO-guarded constraint adds. Column enums are `text`
-- with CHECK constraints whose value sets mirror packages/contracts exactly
-- (the single source of truth for shapes).
--
-- DB-level guarantees required by SPEC §19 (never app-only):
--   * case-insensitive UNIQUE username          -> citext + unique index
--   * duplicate-purchase prevention             -> UNIQUE(transaction_id)
--   * exactly-once token ledger                 -> UNIQUE(idempotency_key)
--   * balances can never go negative            -> token_accounts CHECK >= 0,
--                                                  enforced by a BEFORE INSERT
--                                                  trigger that derives
--                                                  balance_after
--   * durable permanent unlocks                 -> UNIQUE(user_id, song_id)
--   * immutable audit / ledger                  -> append-only guard triggers
-- =============================================================================

-- --- Extensions --------------------------------------------------------------
create extension if not exists citext;      -- case-insensitive username (SPEC §14)
create extension if not exists pgcrypto;    -- gen_random_uuid()

-- =============================================================================
-- Shared helper functions
-- =============================================================================

-- Maintain `updated_at` on mutable tables.
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- Append-only guard for immutable ledger/audit tables. UPDATE is always
-- blocked (rows are immutable). DELETE is blocked too, EXCEPT when a privileged
-- routine opts in by setting `songmoney.allow_purge = 'on'` for its transaction
-- (e.g. account deletion / GDPR erasure, which cascades through these rows —
-- SPEC §7, §15). Triggers are not bypassed by BYPASSRLS, so this is the single
-- controlled escape hatch.
create or replace function public.prevent_mutation()
returns trigger
language plpgsql
as $$
begin
  if tg_op = 'DELETE' and coalesce(current_setting('songmoney.allow_purge', true), 'off') = 'on' then
    return old;  -- privileged purge (account deletion cascade)
  end if;
  raise exception 'table %.% is append-only; % is not permitted',
    tg_table_schema, tg_table_name, tg_op
    using errcode = 'restrict_violation',
          hint = 'set songmoney.allow_purge = ''on'' for privileged account-deletion purges';
  return null;
end;
$$;

-- Is the current request an admin? Based on a Supabase JWT app_metadata claim
-- (no admin column is invented on profiles). Service-role bypasses RLS entirely
-- and is always treated as admin for the protected backend (SPEC §15).
-- `auth.*` helpers exist on Supabase; guarded so the function body never errors
-- if the claim/shape is absent.
create or replace function public.is_admin()
returns boolean
language plpgsql
stable
as $$
declare
  v_role text;
  v_admin text;
begin
  begin
    v_role := current_setting('request.jwt.claim.role', true);
  exception when others then
    v_role := null;
  end;
  if v_role = 'service_role' then
    return true;
  end if;
  begin
    v_admin := current_setting('request.jwt.claims', true)::jsonb #>> '{app_metadata,is_admin}';
  exception when others then
    v_admin := null;
  end;
  return coalesce(v_admin, 'false') = 'true';
end;
$$;

-- =============================================================================
-- Identity & artists
-- =============================================================================

-- profiles: one row per account; equals auth.users.id (SPEC §14).
create table if not exists public.profiles (
  id               uuid primary key references auth.users (id) on delete cascade,
  username         citext not null,
  username_display text   not null,
  is_artist        boolean not null default false,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint profiles_username_len check (char_length(username::text) between 3 and 30),
  constraint profiles_username_shape check (username::text ~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{2,29}$'),
  constraint profiles_username_display_matches check (lower(username_display) = lower(username::text))
);
-- Case-insensitive uniqueness (SPEC §14, §19): citext unique index.
create unique index if not exists profiles_username_key on public.profiles (username);

create table if not exists public.artist_profiles (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null unique references public.profiles (id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 60),
  bio          text check (char_length(bio) <= 1000),
  suspended    boolean not null default false,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create index if not exists artist_profiles_user_id_idx on public.artist_profiles (user_id);

-- =============================================================================
-- Songs, assets, charts
-- =============================================================================

create table if not exists public.songs (
  id                    uuid primary key default gen_random_uuid(),
  artist_id             uuid not null references public.artist_profiles (id) on delete cascade,
  title                 text not null check (char_length(title) between 1 and 200),
  genre                 text check (char_length(genre) <= 60),
  status                text not null default 'processing'
                          check (status in ('processing','ready','published','failed','unpublished','removed')),
  duration_ms           integer check (duration_ms is null or duration_ms >= 0),
  visualizer_mode       text not null default 'bars'
                          check (visualizer_mode in
                            ('bars','waveform','radial','particles','tunnel',
                             'starfield','liquid','pulsegrid','terrain','nebula')),
  visualizer_intensity  text not null default 'standard'
                          check (visualizer_intensity in ('subtle','standard','intense')),
  visualizer_palette    jsonb not null default
                          '{"primary":"#7c3aed","secondary":"#06b6d4","accent":"#ec4899","background":"#05060f"}'::jsonb,
  content_hash          text check (content_hash is null or content_hash ~ '^[0-9a-f]{64}$'),
  published_at          timestamptz,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);
create index if not exists songs_artist_id_idx on public.songs (artist_id);
create index if not exists songs_published_idx on public.songs (published_at desc) where status = 'published';
create index if not exists songs_content_hash_idx on public.songs (content_hash) where content_hash is not null;

create table if not exists public.song_assets (
  id           uuid primary key default gen_random_uuid(),
  song_id      uuid references public.songs (id) on delete cascade,
  artist_id    uuid not null references public.artist_profiles (id) on delete cascade,
  kind         text not null check (kind in ('master','artwork','transcoded_audio','preview','chart')),
  storage_key  text not null unique,
  content_type text not null,
  size_bytes   bigint check (size_bytes is null or size_bytes >= 0),
  content_hash text check (content_hash is null or content_hash ~ '^[0-9a-f]{64}$'),
  uploaded     boolean not null default false,
  created_at   timestamptz not null default now()
);
create index if not exists song_assets_song_id_idx on public.song_assets (song_id);
create index if not exists song_assets_kind_idx on public.song_assets (kind);
create index if not exists song_assets_artist_id_idx on public.song_assets (artist_id);
create index if not exists song_assets_content_hash_idx on public.song_assets (content_hash) where content_hash is not null;

-- The current published chart per (song, difficulty). Mirrors contracts `Chart`.
create table if not exists public.song_charts (
  id                uuid primary key default gen_random_uuid(),
  song_id           uuid not null references public.songs (id) on delete cascade,
  difficulty        text not null check (difficulty in ('easy','medium','hard')),
  algorithm_version text not null check (char_length(algorithm_version) between 1 and 32),
  chart_version     integer not null check (chart_version >= 1),
  audio_duration_ms integer not null check (audio_duration_ms >= 1),
  offset_ms         integer not null,
  lanes             smallint not null default 4 check (lanes = 4),
  max_score         bigint not null check (max_score >= 0),
  note_count        integer not null check (note_count >= 0),
  content_hash      text not null check (content_hash ~ '^[0-9a-f]{64}$'),
  notes             jsonb not null,
  is_current        boolean not null default true,
  created_at        timestamptz not null default now(),
  constraint song_charts_version_uq unique (song_id, difficulty, chart_version)
);
create index if not exists song_charts_song_difficulty_idx on public.song_charts (song_id, difficulty);
create index if not exists song_charts_content_hash_idx on public.song_charts (content_hash);
-- Exactly one current chart per (song, difficulty).
create unique index if not exists song_charts_current_uq
  on public.song_charts (song_id, difficulty) where is_current;

-- Immutable archive of every generated chart (competitive integrity, SPEC §6).
create table if not exists public.chart_versions (
  id                uuid primary key default gen_random_uuid(),
  song_id           uuid not null references public.songs (id) on delete cascade,
  difficulty        text not null check (difficulty in ('easy','medium','hard')),
  chart_version     integer not null check (chart_version >= 1),
  algorithm_version text not null,
  content_hash      text not null check (content_hash ~ '^[0-9a-f]{64}$'),
  created_at        timestamptz not null default now(),
  constraint chart_versions_uq unique (song_id, difficulty, chart_version)
);
create index if not exists chart_versions_song_idx on public.chart_versions (song_id, difficulty);

-- Immutable rights attestation (SPEC §15; pipeline step 4).
create table if not exists public.song_rights_attestations (
  id                    uuid primary key default gen_random_uuid(),
  song_id               uuid not null references public.songs (id) on delete cascade,
  artist_id             uuid not null references public.artist_profiles (id) on delete cascade,
  owns_rights           boolean not null check (owns_rights = true),
  authorized_to_publish boolean not null check (authorized_to_publish = true),
  accepts_terms         boolean not null check (accepts_terms = true),
  terms_version         text not null check (char_length(terms_version) between 1 and 32),
  ip_address            inet,
  user_agent            text,
  created_at            timestamptz not null default now()
);
create index if not exists song_rights_attestations_song_idx on public.song_rights_attestations (song_id);

-- =============================================================================
-- Processing pipeline (SPEC §18, §20)
-- =============================================================================

-- Groups bulk / super-upload jobs (auxiliary; overall progress, SPEC §10).
create table if not exists public.upload_batches (
  id         uuid primary key default gen_random_uuid(),
  artist_id  uuid not null references public.artist_profiles (id) on delete cascade,
  kind       text not null check (kind in ('single','bulk','super_upload')),
  total      integer not null check (total >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists upload_batches_artist_idx on public.upload_batches (artist_id);

-- The durable queue, claimed with FOR UPDATE SKIP LOCKED.
create table if not exists public.processing_jobs (
  id             uuid primary key default gen_random_uuid(),
  song_id        uuid not null references public.songs (id) on delete cascade,
  batch_id       uuid references public.upload_batches (id) on delete set null,
  state          text not null default 'upload_initiated'
                   check (state in
                     ('upload_initiated','upload_completed','file_validation',
                      'rights_attestation_recorded','metadata_extraction',
                      'audio_transcoding','preview_generation','audio_analysis',
                      'chart_easy','chart_medium','chart_hard','quality_validation',
                      'moderation_eligibility','ready_for_publication','published','failed')),
  attempts       integer not null default 0 check (attempts >= 0),
  max_attempts   integer not null default 3 check (max_attempts >= 1),
  failure_reason text check (failure_reason is null or failure_reason in
                     ('file_validation_failed','unsupported_format','metadata_extraction_failed',
                      'transcode_failed','preview_failed','analysis_failed','chart_generation_failed',
                      'quality_validation_failed','worker_timeout','max_attempts_exceeded','internal_error')),
  error_message  text check (error_message is null or char_length(error_message) <= 2000),
  retry_eligible boolean not null default true,
  locked_by      text check (locked_by is null or char_length(locked_by) <= 128),
  locked_at      timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
-- Claim scan: pending (non-terminal) jobs, oldest first (SKIP LOCKED).
create index if not exists processing_jobs_claim_idx
  on public.processing_jobs (created_at)
  where state not in ('published','failed');
create index if not exists processing_jobs_batch_idx on public.processing_jobs (batch_id);
create index if not exists processing_jobs_song_idx on public.processing_jobs (song_id);
create index if not exists processing_jobs_state_idx on public.processing_jobs (state);

-- Append-only transition log (backs the DTO `history` array).
create table if not exists public.processing_job_history (
  id     bigint generated by default as identity primary key,
  job_id uuid not null references public.processing_jobs (id) on delete cascade,
  state  text not null,
  detail text check (detail is null or char_length(detail) <= 2000),
  at     timestamptz not null default now()
);
create index if not exists processing_job_history_job_idx on public.processing_job_history (job_id, at);

-- =============================================================================
-- Campaigns (SPEC §11)
-- =============================================================================

create table if not exists public.campaigns (
  id                   uuid primary key default gen_random_uuid(),
  artist_id            uuid not null references public.artist_profiles (id) on delete cascade,
  title                text not null check (char_length(title) between 1 and 200),
  description          text check (char_length(description) <= 5000),
  cover_asset_id       uuid references public.song_assets (id) on delete set null,
  starts_at            timestamptz,
  ends_at              timestamptz,
  visualizer_mode      text check (visualizer_mode is null or visualizer_mode in
                         ('bars','waveform','radial','particles','tunnel',
                          'starfield','liquid','pulsegrid','terrain','nebula')),
  visualizer_intensity text check (visualizer_intensity is null or visualizer_intensity in ('subtle','standard','intense')),
  visualizer_palette   jsonb,
  featured             boolean not null default false,  -- admin-curated only (SPEC §11)
  status               text not null default 'draft'
                         check (status in ('draft','scheduled','active','expired')),
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  constraint campaigns_window_ck check (starts_at is null or ends_at is null or ends_at >= starts_at)
);
create index if not exists campaigns_artist_idx on public.campaigns (artist_id);
create index if not exists campaigns_schedule_idx on public.campaigns (status, starts_at, ends_at);
create index if not exists campaigns_featured_idx on public.campaigns (featured) where featured;

create table if not exists public.campaign_songs (
  campaign_id uuid not null references public.campaigns (id) on delete cascade,
  song_id     uuid not null references public.songs (id) on delete cascade,
  position    integer not null check (position >= 0),
  free_unlock boolean not null default false,
  primary key (campaign_id, song_id),
  constraint campaign_songs_position_uq unique (campaign_id, position)
);
create index if not exists campaign_songs_song_idx on public.campaign_songs (song_id);

create table if not exists public.campaign_goals (
  id           uuid primary key default gen_random_uuid(),
  campaign_id  uuid not null references public.campaigns (id) on delete cascade,
  kind         text not null check (kind in
                 ('complete_all','complete_every_track','s_grade_any','full_combo','finish_on_hard')),
  params       jsonb,
  reward_badge text
);
create index if not exists campaign_goals_campaign_idx on public.campaign_goals (campaign_id);

create table if not exists public.campaign_participation (
  id           uuid primary key default gen_random_uuid(),
  campaign_id  uuid not null references public.campaigns (id) on delete cascade,
  user_id      uuid not null references public.profiles (id) on delete cascade,
  goal_id      uuid references public.campaign_goals (id) on delete cascade,
  progress     jsonb not null default '{}'::jsonb,
  completed_at timestamptz,
  created_at   timestamptz not null default now(),
  constraint campaign_participation_uq unique (campaign_id, user_id, goal_id)
);
create index if not exists campaign_participation_user_idx on public.campaign_participation (user_id);

-- =============================================================================
-- Economy (SPEC §10)
-- =============================================================================

-- Server-authoritative balances; free vs purchased kept separate. The
-- CHECK >= 0 constraints are the DB-level non-negative-balance guard.
create table if not exists public.token_accounts (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null references public.profiles (id) on delete cascade,
  kind             text not null check (kind in ('upload','unlock')),
  free_balance     integer not null default 0 check (free_balance >= 0),
  purchased_balance integer not null default 0 check (purchased_balance >= 0),
  updated_at       timestamptz not null default now(),
  constraint token_accounts_user_kind_uq unique (user_id, kind)
);
create index if not exists token_accounts_user_idx on public.token_accounts (user_id);

-- Immutable, idempotent ledger. balance_after is DERIVED by the trigger below
-- (any client-supplied value is overwritten), and the token_accounts CHECK
-- aborts the whole INSERT if a bucket would go negative.
create table if not exists public.token_transactions (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references public.profiles (id) on delete cascade,
  kind            text not null check (kind in ('upload','unlock')),
  source          text not null check (source in ('free','purchased')),
  reason          text not null check (reason in
                    ('signup_grant','purchase','super_upload_grant','publish_consume',
                     'unlock_consume','refund','revocation','adjustment')),
  delta           integer not null,
  balance_after   integer not null check (balance_after >= 0),
  idempotency_key text not null check (char_length(idempotency_key) between 1 and 128),
  reference_id    uuid,
  created_at      timestamptz not null default now(),
  constraint token_transactions_idempotency_uq unique (idempotency_key)
);
create index if not exists token_transactions_user_idx on public.token_transactions (user_id, kind, created_at);

-- Apply a ledger row to the matching account bucket, atomically, deriving
-- balance_after. Row-locks the account (UPDATE) so concurrent inserts serialize;
-- the CHECK >= 0 raises and aborts the insert if the bucket would go negative.
create or replace function public.token_tx_apply()
returns trigger
language plpgsql
as $$
declare
  v_balance integer;
begin
  -- Ensure the account exists for (user_id, kind).
  insert into public.token_accounts (user_id, kind)
  values (new.user_id, new.kind)
  on conflict (user_id, kind) do nothing;

  if new.source = 'free' then
    update public.token_accounts
      set free_balance = free_balance + new.delta,
          updated_at = now()
      where user_id = new.user_id and kind = new.kind
      returning free_balance into v_balance;
  else
    update public.token_accounts
      set purchased_balance = purchased_balance + new.delta,
          updated_at = now()
      where user_id = new.user_id and kind = new.kind
      returning purchased_balance into v_balance;
  end if;

  if v_balance is null then
    raise exception 'token_accounts row missing for user % kind %', new.user_id, new.kind
      using errcode = 'no_data_found';
  end if;

  -- Derived, authoritative balance (overrides any client-provided value).
  new.balance_after := v_balance;
  return new;
end;
$$;

-- Apple IAP receipts; UNIQUE(transaction_id) is the duplicate-purchase guard.
create table if not exists public.purchase_transactions (
  id                      uuid primary key default gen_random_uuid(),
  user_id                 uuid not null references public.profiles (id) on delete cascade,
  platform                text not null default 'apple' check (platform in ('apple')),
  product_id              text not null,
  transaction_id          text not null,
  original_transaction_id text,
  status                  text not null default 'pending'
                            check (status in ('pending','verified','refunded','revoked')),
  raw_receipt             jsonb,
  created_at              timestamptz not null default now(),
  updated_at              timestamptz not null default now(),
  constraint purchase_transactions_txn_uq unique (transaction_id)
);
create index if not exists purchase_transactions_user_idx on public.purchase_transactions (user_id);
create index if not exists purchase_transactions_original_idx on public.purchase_transactions (original_transaction_id)
  where original_transaction_id is not null;

create table if not exists public.purchase_entitlements (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references public.profiles (id) on delete cascade,
  entitlement text not null check (entitlement in ('super_upload')),
  purchase_id uuid not null references public.purchase_transactions (id) on delete cascade,
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  constraint purchase_entitlements_user_entitlement_uq unique (user_id, entitlement)
);
create index if not exists purchase_entitlements_user_idx on public.purchase_entitlements (user_id);

-- Permanent unlocks: UNIQUE(user_id, song_id) so replays never re-charge.
create table if not exists public.player_song_unlocks (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles (id) on delete cascade,
  song_id    uuid not null references public.songs (id) on delete cascade,
  source     text not null check (source in ('token','free_campaign','grant')),
  created_at timestamptz not null default now(),
  constraint player_song_unlocks_uq unique (user_id, song_id)
);
create index if not exists player_song_unlocks_song_idx on public.player_song_unlocks (song_id);

-- =============================================================================
-- Gameplay & competition (SPEC §16; Phase 2/4 fill logic)
-- =============================================================================

create table if not exists public.gameplay_sessions (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles (id) on delete cascade,
  song_id    uuid not null references public.songs (id) on delete cascade,
  chart_id   uuid not null references public.song_charts (id) on delete cascade,
  difficulty text not null check (difficulty in ('easy','medium','hard')),
  started_at timestamptz not null default now(),
  ranked     boolean not null default true,
  status     text not null default 'open' check (status in ('open','submitted','invalid')),
  created_at timestamptz not null default now()
);
create index if not exists gameplay_sessions_user_idx on public.gameplay_sessions (user_id);
create index if not exists gameplay_sessions_chart_idx on public.gameplay_sessions (chart_id);

create table if not exists public.score_submissions (
  id              uuid primary key default gen_random_uuid(),
  session_id      uuid not null unique references public.gameplay_sessions (id) on delete cascade,
  user_id         uuid not null references public.profiles (id) on delete cascade,
  song_id         uuid not null references public.songs (id) on delete cascade,
  chart_id        uuid not null references public.song_charts (id) on delete cascade,
  score           bigint not null check (score >= 0),
  accuracy        numeric(5,2) not null check (accuracy >= 0 and accuracy <= 100),
  max_combo       integer not null check (max_combo >= 0),
  grade           text not null check (grade in ('D','C','B','A','S')),
  full_combo      boolean not null default false,
  perfect_play    boolean not null default false,
  judgment_counts jsonb not null,
  flagged         boolean not null default false,
  created_at      timestamptz not null default now()
);
create index if not exists score_submissions_user_idx on public.score_submissions (user_id);
create index if not exists score_submissions_chart_idx on public.score_submissions (chart_id);
-- Fast ranking scans (SPEC §16): best scores per chart and per (song,difficulty).
create index if not exists score_submissions_chart_score_idx
  on public.score_submissions (chart_id, score desc);
create index if not exists score_submissions_song_score_idx
  on public.score_submissions (song_id, score desc);

create table if not exists public.leaderboard_entries (
  id                 uuid primary key default gen_random_uuid(),
  chart_id           uuid not null references public.song_charts (id) on delete cascade,
  song_id            uuid not null references public.songs (id) on delete cascade,
  difficulty         text not null check (difficulty in ('easy','medium','hard')),
  user_id            uuid not null references public.profiles (id) on delete cascade,
  best_score         bigint not null check (best_score >= 0),
  best_submission_id uuid not null references public.score_submissions (id) on delete cascade,
  updated_at         timestamptz not null default now(),
  constraint leaderboard_entries_chart_user_uq unique (chart_id, user_id)
);
-- Ranking indexes (SPEC §16 / task): per-chart and per-(song,difficulty).
create index if not exists leaderboard_entries_chart_rank_idx
  on public.leaderboard_entries (chart_id, best_score desc);
create index if not exists leaderboard_entries_song_difficulty_rank_idx
  on public.leaderboard_entries (song_id, difficulty, best_score desc);
create index if not exists leaderboard_entries_user_idx on public.leaderboard_entries (user_id);

-- =============================================================================
-- Progression (SPEC §9)
-- =============================================================================

create table if not exists public.player_progression (
  user_id    uuid primary key references public.profiles (id) on delete cascade,
  xp         bigint not null default 0 check (xp >= 0),
  level      integer not null default 1 check (level >= 1),
  rank_tier  text not null default 'rookie'
               check (rank_tier in ('rookie','pulse','rhythm','tempo','resonance','harmonic','virtuoso','legend')),
  stars      integer not null default 0 check (stars >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.achievements (
  id          uuid primary key default gen_random_uuid(),
  code        text not null unique,
  title       text,
  description text,
  category    text,
  created_at  timestamptz not null default now()
);

create table if not exists public.player_achievements (
  user_id        uuid not null references public.profiles (id) on delete cascade,
  achievement_id uuid not null references public.achievements (id) on delete cascade,
  unlocked_at    timestamptz not null default now(),
  primary key (user_id, achievement_id)
);

-- =============================================================================
-- Analytics (SPEC §12)
-- =============================================================================

create table if not exists public.analytics_events (
  id          bigint generated by default as identity primary key,
  event_type  text not null check (event_type in
                ('impression','page_view','preview_play','unlock','gameplay_start',
                 'completed_play','spotify_click','soundcloud_click','profile_view',
                 'repeat_play','campaign_join')),
  artist_id   uuid references public.artist_profiles (id) on delete set null,
  song_id     uuid references public.songs (id) on delete set null,
  campaign_id uuid references public.campaigns (id) on delete set null,
  user_id     uuid references public.profiles (id) on delete set null,
  props       jsonb,
  occurred_at timestamptz not null default now()
);
create index if not exists analytics_events_artist_idx on public.analytics_events (artist_id, occurred_at);
create index if not exists analytics_events_song_idx on public.analytics_events (song_id, occurred_at);
create index if not exists analytics_events_type_idx on public.analytics_events (event_type, occurred_at);

create table if not exists public.analytics_aggregates (
  id       bigint generated by default as identity primary key,
  scope    text not null check (scope in ('song','campaign','artist')),
  scope_id uuid not null,
  metric   text not null,
  period   date not null,
  value    bigint not null,
  constraint analytics_aggregates_uq unique (scope, scope_id, metric, period)
);
create index if not exists analytics_aggregates_scope_idx on public.analytics_aggregates (scope, scope_id, period);

-- =============================================================================
-- Discovery links & moderation (SPEC §13, §15)
-- =============================================================================

create table if not exists public.external_links (
  id          uuid primary key default gen_random_uuid(),
  owner_type  text not null check (owner_type in ('song','artist')),
  owner_id    uuid not null,  -- polymorphic (song_id or artist_id); enforced in app
  provider    text not null check (provider in ('spotify','soundcloud')),
  kind        text not null check (kind in ('artist','track','album')),
  url         text not null check (char_length(url) <= 2048),
  resource_id text check (resource_id is null or char_length(resource_id) <= 256),
  enriched    boolean not null default false,
  created_at  timestamptz not null default now()
);
create index if not exists external_links_owner_idx on public.external_links (owner_type, owner_id);

create table if not exists public.reports (
  id          uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles (id) on delete cascade,
  target_type text not null check (target_type in ('song','artist','campaign')),
  target_id   uuid not null,
  reason      text not null check (reason in
                ('copyright','inappropriate_content','spam','impersonation','other')),
  details     text check (details is null or char_length(details) <= 2000),
  status      text not null default 'open' check (status in ('open','under_review','actioned','dismissed')),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists reports_status_idx on public.reports (status, created_at);
create index if not exists reports_target_idx on public.reports (target_type, target_id);

create table if not exists public.moderation_actions (
  id          uuid primary key default gen_random_uuid(),
  actor_id    uuid not null references public.profiles (id) on delete restrict,
  action      text not null check (action in
                ('remove_song','unpublish','suspend_artist','block_user',
                 'approve_featured','restore','dismiss_report')),
  target_type text not null,
  target_id   uuid not null,
  report_id   uuid references public.reports (id) on delete set null,
  notes       text,
  created_at  timestamptz not null default now()
);
create index if not exists moderation_actions_target_idx on public.moderation_actions (target_type, target_id);

create table if not exists public.copyright_requests (
  id                    uuid primary key default gen_random_uuid(),
  song_id               uuid not null references public.songs (id) on delete cascade,
  claimant_name         text not null check (char_length(claimant_name) between 1 and 200),
  claimant_email        text not null check (char_length(claimant_email) <= 254),
  claimant_organization text check (claimant_organization is null or char_length(claimant_organization) <= 200),
  complaint_details     text not null check (char_length(complaint_details) between 1 and 5000),
  sworn_statement       boolean not null check (sworn_statement = true),
  status                text not null default 'open' check (status in ('open','under_review','actioned','dismissed')),
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);
create index if not exists copyright_requests_song_idx on public.copyright_requests (song_id);
create index if not exists copyright_requests_status_idx on public.copyright_requests (status, created_at);

-- =============================================================================
-- Catalog / reference tables (IAP product + free-grant definitions, SPEC §10).
-- Addition beyond SPEC §19 (which says "at least"): the seed (0003_seed.sql)
-- needs a home for product/grant config. Public-read, service-role write.
-- =============================================================================

create table if not exists public.token_products (
  id                uuid primary key default gen_random_uuid(),
  sku               text not null unique,              -- stable internal id
  apple_product_id  text unique,                       -- StoreKit product id (Phase 3)
  kind              text check (kind is null or kind in ('upload','unlock')),  -- null = entitlement
  entitlement       text check (entitlement is null or entitlement in ('super_upload')),
  token_amount      integer check (token_amount is null or token_amount >= 0),
  price_usd_cents   integer not null check (price_usd_cents >= 0),
  active            boolean not null default true,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  -- a product either grants tokens of a kind, or grants an entitlement.
  constraint token_products_shape_ck check (
    (kind is not null and token_amount is not null and entitlement is null)
    or (entitlement is not null and kind is null and token_amount is null)
  )
);

create table if not exists public.free_grant_definitions (
  id          uuid primary key default gen_random_uuid(),
  kind        text not null check (kind in ('upload','unlock')),
  amount      integer not null check (amount >= 0),
  reason      text not null check (reason in ('signup_grant')),
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  constraint free_grant_definitions_kind_reason_uq unique (kind, reason)
);

-- =============================================================================
-- Triggers
-- =============================================================================

-- updated_at maintenance on mutable tables.
do $$
declare
  t text;
  mutable_tables text[] := array[
    'profiles','artist_profiles','songs','upload_batches','processing_jobs',
    'campaigns','token_accounts','purchase_transactions','player_progression',
    'leaderboard_entries','reports','copyright_requests','token_products'
  ];
begin
  foreach t in array mutable_tables loop
    execute format('drop trigger if exists set_updated_at on public.%I', t);
    execute format(
      'create trigger set_updated_at before update on public.%I
         for each row execute function public.set_updated_at()', t);
  end loop;
end;
$$;

-- Append-only guards on immutable ledger / audit tables.
do $$
declare
  t text;
  append_only_tables text[] := array[
    'token_transactions','chart_versions','song_rights_attestations',
    'processing_job_history','moderation_actions','analytics_events'
  ];
begin
  foreach t in array append_only_tables loop
    execute format('drop trigger if exists prevent_mutation on public.%I', t);
    execute format(
      'create trigger prevent_mutation before update or delete on public.%I
         for each row execute function public.prevent_mutation()', t);
  end loop;
end;
$$;

-- Token ledger -> balance application (derives balance_after, guards non-negative).
drop trigger if exists token_tx_apply on public.token_transactions;
create trigger token_tx_apply
  before insert on public.token_transactions
  for each row execute function public.token_tx_apply();
