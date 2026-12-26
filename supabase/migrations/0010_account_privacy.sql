-- =============================================================================
-- song.money Rhythm — 0010_account_privacy.sql
-- Phase-7 FOUNDATION: account lifecycle (deletion + export), policy/terms +
-- privacy consent, and the atomic moderation-takedown RPC (SPEC §14, §15).
--
-- This migration adds ONLY NEW structure. It does NOT edit 0001-0009. The
-- moderation/reporting + account/privacy build agents (and the `reports` /
-- `account` API module skeletons) build on what is defined here.
--
-- WHAT ALREADY EXISTS (0001/0005; REUSED, not duplicated):
--   * reports, moderation_actions, user_blocks        (content reporting + audit)
--   * copyright_requests                               (DMCA / takedown intake)
--   * the append-only `prevent_mutation` trigger on token_transactions /
--     moderation_actions (so those rows can never be updated or deleted)
--   * set_updated_at() / is_admin() helpers
--
-- WHY ACCOUNT DELETION ANONYMIZES RATHER THAN DROPS THE ROW: profiles is the
-- parent of the append-only `token_transactions` ledger via ON DELETE CASCADE,
-- and `prevent_mutation` forbids deleting a ledger row. So a profile referenced
-- by the ledger CANNOT be deleted. `purge_account` therefore ERASES PII in place
-- (a tombstone profile) and deletes the player's personal gameplay/progression
-- data, while RETAINING the legally-required records (token ledger, purchases,
-- moderation history) pointing at the anonymized tombstone. See docs/PHASE7.md.
--
-- Idempotent: create-if-not-exists, drop-then-create policies, CREATE OR REPLACE
-- functions, guarded grants — consistent with 0001/0002/0006/0009.
-- =============================================================================

-- =============================================================================
-- 1. Policy versions + terms acceptance + privacy consent (SPEC §14, §15)
-- =============================================================================

-- Published policy documents the client must show + require acceptance of.
-- Public-read; service-role writes new versions.
create table if not exists public.policy_versions (
  kind         text not null check (kind in ('terms','privacy')),
  version      text not null check (char_length(version) between 1 and 40),
  effective_at timestamptz not null default now(),
  url          text check (url is null or char_length(url) <= 2048),
  content_hash text check (content_hash is null or content_hash ~ '^[0-9a-f]{64}$'),
  summary      text check (summary is null or char_length(summary) <= 500),
  created_at   timestamptz not null default now(),
  primary key (kind, version)
);
create index if not exists policy_versions_current_idx
  on public.policy_versions (kind, effective_at desc);

-- Immutable record that a user accepted a specific policy version (audit trail
-- for App Store / legal). Retained across account deletion as proof of consent
-- (the tombstone profile keeps it referenceable).
create table if not exists public.terms_acceptances (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references public.profiles (id) on delete cascade,
  policy_kind    text not null check (policy_kind in ('terms','privacy')),
  policy_version text not null check (char_length(policy_version) between 1 and 40),
  accepted_at    timestamptz not null default now(),
  constraint terms_acceptances_version_fk
    foreign key (policy_kind, policy_version)
    references public.policy_versions (kind, version) on delete restrict,
  constraint terms_acceptances_uq unique (user_id, policy_kind, policy_version)
);
create index if not exists terms_acceptances_user_idx
  on public.terms_acceptances (user_id, policy_kind);

-- Granular privacy consent toggles (e.g. analytics). One row per (user, kind).
create table if not exists public.privacy_consents (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references public.profiles (id) on delete cascade,
  consent_kind text not null check (consent_kind in ('analytics','marketing_email')),
  granted      boolean not null default false,
  updated_at   timestamptz not null default now(),
  constraint privacy_consents_uq unique (user_id, consent_kind)
);
create index if not exists privacy_consents_user_idx
  on public.privacy_consents (user_id);

-- =============================================================================
-- 2. Account deletion + data export requests (SPEC §14, App Store §15)
-- =============================================================================

-- Self-service account deletion with a grace period before an irreversible
-- purge. One ACTIVE request per user is enforced with a partial unique index
-- (a user may re-request after a prior request terminated).
create table if not exists public.account_deletion_requests (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.profiles (id) on delete cascade,
  status        text not null default 'grace_period'
                  check (status in ('grace_period','purging','purged','cancelled')),
  reason        text check (reason is null or char_length(reason) <= 1000),
  requested_at  timestamptz not null default now(),
  grace_until   timestamptz not null,
  purged_at     timestamptz,
  cancelled_at  timestamptz
);
create unique index if not exists account_deletion_requests_active_uq
  on public.account_deletion_requests (user_id)
  where status in ('grace_period','purging');
create index if not exists account_deletion_requests_due_idx
  on public.account_deletion_requests (grace_until)
  where status = 'grace_period';

-- "Download my data" requests. The bundle is assembled asynchronously and
-- delivered as a short-lived signed R2 URL (never a public object).
create table if not exists public.data_export_requests (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.profiles (id) on delete cascade,
  status        text not null default 'requested'
                  check (status in ('requested','processing','ready','expired','failed')),
  requested_at  timestamptz not null default now(),
  ready_at      timestamptz,
  storage_key   text check (storage_key is null or char_length(storage_key) <= 1024),
  expires_at    timestamptz,
  error         text check (error is null or char_length(error) <= 2000)
);
create index if not exists data_export_requests_user_idx
  on public.data_export_requests (user_id, requested_at desc);
create index if not exists data_export_requests_active_idx
  on public.data_export_requests (status) where status in ('requested','processing');

-- =============================================================================
-- 3. Moderation-takedown support: a campaign "hidden by moderation" flag
-- -----------------------------------------------------------------------------
-- campaigns.status is a LIFECYCLE enum (draft/scheduled/active/expired/archived)
-- with no removed/unpublished state, so a moderation takedown of a campaign
-- cannot overload it. A dedicated boolean keeps the two concerns independent;
-- the campaigns read paths AND against `moderation_hidden = false` (wired by the
-- campaigns/admin build agents — see docs/PHASE7.md rootLevelNeeds).
-- =============================================================================
alter table public.campaigns
  add column if not exists moderation_hidden boolean not null default false;

-- Extend the content-report target kinds to include `user` (harassment /
-- impersonation reports). Additive: the existing song/artist/campaign values
-- are unchanged. Mirrors contracts `ReportKind`.
alter table public.reports drop constraint if exists reports_target_type_check;
alter table public.reports
  add constraint reports_target_type_check
  check (target_type in ('song','artist','campaign','user'));

-- =============================================================================
-- 4. updated_at trigger on the new mutable table (privacy_consents)
-- =============================================================================
drop trigger if exists set_updated_at on public.privacy_consents;
create trigger set_updated_at before update on public.privacy_consents
  for each row execute function public.set_updated_at();

-- =============================================================================
-- 4b. Extend the append-only guard with a NARROW privacy-scrub UPDATE hatch
-- -----------------------------------------------------------------------------
-- The append-only `prevent_mutation` trigger (0001) already opens a DELETE hatch
-- under the transaction-local `songmoney.allow_purge = 'on'` flag (account-
-- deletion cascade). The Phase-7 purge must ALSO scrub residual PII IN PLACE on
-- two append-only tables while KEEPING the row:
--   * song_rights_attestations — null ip_address + user_agent (device PII),
--     keeping the legal publish attestation (owns_rights / terms_version).
--   * analytics_events          — null user_id (de-link behavioral data).
-- So we widen the guard to also permit UPDATE, but ONLY on those two tables and
-- ONLY while the purge flag is set. The immutable token ledger + moderation audit
-- remain un-updatable under any flag (defence of the financial/compliance record).
-- Preexisting behaviour (flag off, or DELETE under the flag) is unchanged.
-- =============================================================================
create or replace function public.prevent_mutation()
returns trigger
language plpgsql
as $$
begin
  if coalesce(current_setting('songmoney.allow_purge', true), 'off') = 'on' then
    if tg_op = 'DELETE' then
      return old;  -- privileged purge (account-deletion cascade)
    elsif tg_op = 'UPDATE'
          and tg_table_name in ('song_rights_attestations', 'analytics_events') then
      return new;  -- privileged PII scrub / de-link (row retained)
    end if;
  end if;
  raise exception 'table %.% is append-only; % is not permitted',
    tg_table_schema, tg_table_name, tg_op
    using errcode = 'restrict_violation',
          hint = 'set songmoney.allow_purge = ''on'' for privileged account-deletion purges';
  return null;
end;
$$;

-- =============================================================================
-- 5. RPC: purge_account — atomic, irreversible account-deletion purge
-- -----------------------------------------------------------------------------
-- Runs as ONE transaction (all-or-nothing). SECURITY DEFINER; EXECUTE granted
-- to service_role only (invoked by the account module after the grace period,
-- or by support). Given p_user_id it:
--   * ANONYMIZES the identity: auth.users.email -> unique tombstone address;
--     profiles.username/display -> `deleted_<hex>`; artist_profiles display/bio
--     cleared + suspended; reports.details authored by the user erased.
--   * DELETES the player's personal data: the gameplay chain (gameplay_sessions
--     cascades score_submissions -> leaderboard_entries + progression_awards),
--     progression, stars, achievements, challenge progress, campaign
--     participation, permanent unlocks, passkeys, and blocks, plus this user's
--     privacy consents + data-export requests.
--   * RETAINS (legally): token_accounts + the append-only token_transactions
--     ledger, purchase_transactions / entitlements, moderation_actions history,
--     and terms_acceptances (consent proof) — all pointing at the tombstone.
--   * NOTE: full auth.users anonymization beyond `email` (phone, metadata,
--     identities) + disabling login is done by the account module via the
--     Supabase Admin API — see docs/PHASE7.md rootLevelNeeds. This RPC owns the
--     public-schema purge, which is the part that must be transactional.
-- Returns a jsonb summary of what was anonymized / deleted.
-- =============================================================================
create or replace function public.purge_account(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_hex         text := substr(replace(p_user_id::text, '-', ''), 1, 21);
  v_username    text := 'deleted_' || v_hex;   -- 29 chars, matches username shape
  v_gameplay    integer := 0;
  v_is_artist   boolean;
begin
  -- Lock the profile row for the duration (serializes a concurrent purge).
  perform 1 from public.profiles where id = p_user_id for update;
  if not found then
    raise exception 'profile % not found', p_user_id using errcode = 'no_data_found';
  end if;

  -- --- Anonymize identity ---------------------------------------------------
  update auth.users
    set email = 'deleted+' || p_user_id::text || '@deleted.invalid'
    where id = p_user_id;

  update public.profiles
    set username = v_username,
        username_display = v_username,
        is_artist = is_artist
    where id = p_user_id;

  update public.artist_profiles
    set display_name = 'Deleted Artist',
        bio = null,
        suspended = true
    where user_id = p_user_id
    returning true into v_is_artist;

  -- Erase free-text PII in reports this user FILED; keep the rows (moderation
  -- history). reports is mutable (set_updated_at), so UPDATE is allowed.
  update public.reports set details = null
    where reporter_id = p_user_id and details is not null;

  -- Open the narrow append-only PII-scrub hatch for THIS transaction only
  -- (transaction-local; see prevent_mutation above). It permits the two UPDATEs
  -- below and nothing else of consequence (the ledger/audit stay immutable).
  perform set_config('songmoney.allow_purge', 'on', true);

  -- Clear the residual device PII captured on the user's rights attestations
  -- (ip_address + user_agent) while KEEPING the immutable attestation itself
  -- (owns_rights / authorized_to_publish / terms_version are the legal record of
  -- the publish grant). Scoped to the attestations of THIS user's artist profile.
  update public.song_rights_attestations
    set ip_address = null, user_agent = null
    where artist_id in (select id from public.artist_profiles where user_id = p_user_id)
      and (ip_address is not null or user_agent is not null);

  -- De-link behavioral analytics from the person. analytics_events.user_id has an
  -- ON DELETE SET NULL FK — the schema's intent is that behavioral rows survive
  -- (aggregate signal) but no longer point at the deleted user. A purge nulls it
  -- explicitly (the profile row is anonymized in place, not dropped, so the FK's
  -- own SET NULL never fires).
  update public.analytics_events set user_id = null where user_id = p_user_id;

  -- Close the hatch again for the remainder of the transaction.
  perform set_config('songmoney.allow_purge', 'off', true);

  -- --- Delete personal gameplay / progression data --------------------------
  -- The gameplay chain cascades: gameplay_sessions -> score_submissions ->
  -- (leaderboard_entries, progression_awards).
  with del as (
    delete from public.gameplay_sessions where user_id = p_user_id returning 1
  )
  select count(*) from del into v_gameplay;

  delete from public.player_progression        where user_id = p_user_id;
  delete from public.player_progression_totals  where user_id = p_user_id;
  delete from public.player_song_stars          where user_id = p_user_id;
  delete from public.player_achievements        where user_id = p_user_id;
  delete from public.challenge_progress         where user_id = p_user_id;
  delete from public.campaign_participation     where user_id = p_user_id;
  delete from public.player_song_unlocks        where user_id = p_user_id;
  delete from public.webauthn_credentials       where user_id = p_user_id;
  delete from public.webauthn_challenges        where user_id = p_user_id;
  delete from public.user_blocks
    where blocker_id = p_user_id or blocked_id = p_user_id;

  -- Account-service state (not legally retained).
  delete from public.privacy_consents    where user_id = p_user_id;
  delete from public.data_export_requests where user_id = p_user_id;

  -- --- Mark the deletion request terminal -----------------------------------
  update public.account_deletion_requests
    set status = 'purged', purged_at = now()
    where user_id = p_user_id and status in ('grace_period','purging');

  return jsonb_build_object(
    'user_id', p_user_id,
    'anonymized', true,
    'was_artist', coalesce(v_is_artist, false),
    'gameplay_sessions_deleted', v_gameplay,
    'rights_attestations_scrubbed', true,
    'analytics_delinked', true,
    'retained', jsonb_build_array(
      'token_accounts','token_transactions','purchase_transactions',
      'purchase_entitlements','moderation_actions','terms_acceptances'
    ),
    'purged_at', now()
  );
end;
$$;

-- =============================================================================
-- 6. RPC: moderation_takedown — atomic (un)publish of a song/campaign + audit
-- -----------------------------------------------------------------------------
-- Replaces the two-statement "change status, then append audit" pattern the
-- admin module flagged (services/api/src/modules/admin/store.ts ATOMICITY NOTE)
-- with a single transaction: the authoritative state change AND the immutable
-- moderation_actions audit row commit together, and an optional source report is
-- marked actioned in the same transaction. SECURITY DEFINER; service_role only.
--
-- p_action:
--   'unpublish_song'     song.status -> 'unpublished', published_at cleared
--   'remove_song'        song.status -> 'removed',      published_at cleared
--   'unpublish_campaign' campaign.moderation_hidden -> true
--   'restore'            song.status -> 'published' (p_target_type='song') OR
--                        campaign.moderation_hidden -> false (='campaign')
-- Returns jsonb { target_type, target_id, action, moderation_action_id,
--                 report_actioned }.
-- =============================================================================
create or replace function public.moderation_takedown(
  p_actor_id    uuid,
  p_target_type text,
  p_target_id   uuid,
  p_action      text,
  p_report_id   uuid default null,
  p_notes       text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_audit_action  text;
  v_action_id     uuid;
  v_report_done   boolean := false;
  v_found         boolean := false;
begin
  if p_target_type not in ('song','campaign') then
    raise exception 'unsupported takedown target %', p_target_type
      using errcode = 'invalid_parameter_value';
  end if;

  -- Apply the authoritative state change + decide the audited action verb.
  if p_target_type = 'song' then
    if p_action = 'unpublish_song' then
      update public.songs set status = 'unpublished', published_at = null
        where id = p_target_id;
      v_audit_action := 'unpublish';
    elsif p_action = 'remove_song' then
      update public.songs set status = 'removed', published_at = null
        where id = p_target_id;
      v_audit_action := 'remove_song';
    elsif p_action = 'restore' then
      update public.songs
        set status = 'published', published_at = coalesce(published_at, now())
        where id = p_target_id;
      v_audit_action := 'restore';
    else
      raise exception 'invalid song action %', p_action
        using errcode = 'invalid_parameter_value';
    end if;
  else  -- campaign
    if p_action = 'unpublish_campaign' then
      update public.campaigns set moderation_hidden = true where id = p_target_id;
      v_audit_action := 'unpublish';
    elsif p_action = 'restore' then
      update public.campaigns set moderation_hidden = false where id = p_target_id;
      v_audit_action := 'restore';
    else
      raise exception 'invalid campaign action %', p_action
        using errcode = 'invalid_parameter_value';
    end if;
  end if;

  get diagnostics v_found = row_count;
  if v_found = false then
    raise exception '% % not found for takedown', p_target_type, p_target_id
      using errcode = 'no_data_found';
  end if;

  -- Append the immutable audit row (same transaction).
  insert into public.moderation_actions
    (actor_id, action, target_type, target_id, report_id, notes)
  values
    (p_actor_id, v_audit_action, p_target_type, p_target_id, p_report_id, p_notes)
  returning id into v_action_id;

  -- Mark the originating report actioned, if one was supplied.
  if p_report_id is not null then
    update public.reports set status = 'actioned'
      where id = p_report_id and status in ('open','under_review');
    get diagnostics v_report_done = row_count;
  end if;

  return jsonb_build_object(
    'target_type', p_target_type,
    'target_id', p_target_id,
    'action', p_action,
    'moderation_action_id', v_action_id,
    'report_actioned', v_report_done
  );
end;
$$;

-- =============================================================================
-- 7. RLS — owner-read on user-scoped tables; moderation/admin writes are
--    service-role only (the API uses the BYPASSRLS service key, as elsewhere).
-- =============================================================================
alter table public.policy_versions           enable row level security;
alter table public.terms_acceptances          enable row level security;
alter table public.privacy_consents           enable row level security;
alter table public.account_deletion_requests  enable row level security;
alter table public.data_export_requests       enable row level security;

-- policy_versions: public read (clients must fetch the current version).
drop policy if exists policy_versions_public_read on public.policy_versions;
create policy policy_versions_public_read on public.policy_versions
  for select to anon, authenticated using (true);

-- terms_acceptances: a user reads + inserts their OWN acceptances.
drop policy if exists terms_acceptances_owner_read on public.terms_acceptances;
create policy terms_acceptances_owner_read on public.terms_acceptances
  for select to authenticated using (user_id = auth.uid());
drop policy if exists terms_acceptances_owner_insert on public.terms_acceptances;
create policy terms_acceptances_owner_insert on public.terms_acceptances
  for insert to authenticated with check (user_id = auth.uid());

-- privacy_consents: a user reads + upserts their OWN toggles.
drop policy if exists privacy_consents_owner_read on public.privacy_consents;
create policy privacy_consents_owner_read on public.privacy_consents
  for select to authenticated using (user_id = auth.uid());
drop policy if exists privacy_consents_owner_write on public.privacy_consents;
create policy privacy_consents_owner_write on public.privacy_consents
  for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- account_deletion_requests: a user reads + files + cancels their OWN request.
-- The purge itself is service-role only (no policy needed — BYPASSRLS).
drop policy if exists account_deletion_owner_read on public.account_deletion_requests;
create policy account_deletion_owner_read on public.account_deletion_requests
  for select to authenticated using (user_id = auth.uid());
drop policy if exists account_deletion_owner_insert on public.account_deletion_requests;
create policy account_deletion_owner_insert on public.account_deletion_requests
  for insert to authenticated with check (user_id = auth.uid());
drop policy if exists account_deletion_owner_update on public.account_deletion_requests;
create policy account_deletion_owner_update on public.account_deletion_requests
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- data_export_requests: a user reads + files their OWN export requests.
drop policy if exists data_export_owner_read on public.data_export_requests;
create policy data_export_owner_read on public.data_export_requests
  for select to authenticated using (user_id = auth.uid());
drop policy if exists data_export_owner_insert on public.data_export_requests;
create policy data_export_owner_insert on public.data_export_requests
  for insert to authenticated with check (user_id = auth.uid());

-- =============================================================================
-- 8. EXECUTE grants: both RPCs are service-role only (SECURITY DEFINER).
-- =============================================================================
do $$
begin
  revoke all on function public.purge_account(uuid) from public;
  revoke all on function public.moderation_takedown(uuid, text, uuid, text, uuid, text) from public;
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.purge_account(uuid) to service_role;
    grant execute on function public.moderation_takedown(uuid, text, uuid, text, uuid, text) to service_role;
  end if;
end;
$$;

-- =============================================================================
-- 9. Dev bootstrap: an initial policy version per kind so the terms-acceptance
--    gate is exercisable locally. CLEARLY-LABELLED dev seed (SPEC §24) — safe
--    and idempotent; a real environment publishes its own versions.
-- =============================================================================
insert into public.policy_versions (kind, version, effective_at, summary)
values
  ('terms',   '2026-01-01', now(), 'Initial Terms of Service (dev bootstrap).'),
  ('privacy', '2026-01-01', now(), 'Initial Privacy Policy (dev bootstrap).')
on conflict (kind, version) do nothing;
