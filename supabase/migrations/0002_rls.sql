-- =============================================================================
-- song.money Rhythm — 0002_rls.sql
-- Row-Level Security (SPEC §17, §19; DATA_MODEL.md "RLS summary").
--
-- The API uses the service-role key (BYPASSRLS) and asserts ownership in code.
-- These policies are the backstop for any anon/authenticated-key access from
-- the public websites and direct Supabase clients. Idempotent: RLS enable is a
-- no-op if already on; every policy is dropped-then-created.
--
-- Intent:
--   owner        = the authenticated account that owns the row
--   public read  = anon + authenticated may SELECT (published / public data)
--   service-only = RLS on, NO anon/auth policy -> only service-role (bypass)
--                  can touch it (tokens, purchases, processing, raw analytics,
--                  rights attestations, moderation internals)
--   admin        = public.is_admin() (service-role or JWT app_metadata.is_admin)
-- =============================================================================

-- Caller's artist id (null if the account has no artist profile). Used by
-- owner policies on artist-owned rows.
create or replace function public.current_artist_id()
returns uuid
language sql
stable
as $$
  select id from public.artist_profiles where user_id = auth.uid()
$$;

-- --- Enable RLS on every table ----------------------------------------------
do $$
declare
  t text;
  all_tables text[] := array[
    'profiles','artist_profiles','songs','song_assets','song_charts',
    'chart_versions','song_rights_attestations','upload_batches',
    'processing_jobs','processing_job_history','campaigns','campaign_songs',
    'campaign_goals','campaign_participation','token_accounts',
    'token_transactions','purchase_transactions','purchase_entitlements',
    'player_song_unlocks','gameplay_sessions','score_submissions',
    'leaderboard_entries','player_progression','achievements',
    'player_achievements','analytics_events','analytics_aggregates',
    'external_links','reports','moderation_actions','copyright_requests',
    'token_products','free_grant_definitions'
  ];
begin
  foreach t in array all_tables loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
end;
$$;

-- --- Public read views (narrowed; SPEC §14 public username, §9 profiles) -----
create or replace view public.public_profiles as
  select id, username, username_display, is_artist, created_at
  from public.profiles;

-- =============================================================================
-- Policies
-- =============================================================================

-- profiles: owner self-access only (public reads go through public_profiles).
drop policy if exists profiles_select_own on public.profiles;
create policy profiles_select_own on public.profiles
  for select to authenticated using (id = auth.uid());
drop policy if exists profiles_insert_own on public.profiles;
create policy profiles_insert_own on public.profiles
  for insert to authenticated with check (id = auth.uid());
drop policy if exists profiles_update_own on public.profiles;
create policy profiles_update_own on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

-- artist_profiles: owner read/write; public read of non-suspended.
drop policy if exists artist_profiles_owner on public.artist_profiles;
create policy artist_profiles_owner on public.artist_profiles
  for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists artist_profiles_public_read on public.artist_profiles;
create policy artist_profiles_public_read on public.artist_profiles
  for select to anon, authenticated using (suspended = false);

-- songs: owner full; public read when published.
drop policy if exists songs_owner on public.songs;
create policy songs_owner on public.songs
  for all to authenticated
  using (artist_id = public.current_artist_id())
  with check (artist_id = public.current_artist_id());
drop policy if exists songs_public_read on public.songs;
create policy songs_public_read on public.songs
  for select to anon, authenticated using (status = 'published');

-- song_assets: owner only (masters never public; derived via signed URLs).
drop policy if exists song_assets_owner on public.song_assets;
create policy song_assets_owner on public.song_assets
  for all to authenticated
  using (artist_id = public.current_artist_id())
  with check (artist_id = public.current_artist_id());

-- song_charts: owner read; public read when parent song published.
drop policy if exists song_charts_owner_read on public.song_charts;
create policy song_charts_owner_read on public.song_charts
  for select to authenticated
  using (song_id in (select id from public.songs where artist_id = public.current_artist_id()));
drop policy if exists song_charts_public_read on public.song_charts;
create policy song_charts_public_read on public.song_charts
  for select to anon, authenticated
  using (song_id in (select id from public.songs where status = 'published'));

-- chart_versions, song_rights_attestations, upload_batches, processing_jobs,
-- processing_job_history: service-role only (no anon/auth policy).

-- campaigns: owner full; public read when active or expired (read-only history).
drop policy if exists campaigns_owner on public.campaigns;
create policy campaigns_owner on public.campaigns
  for all to authenticated
  using (artist_id = public.current_artist_id())
  with check (artist_id = public.current_artist_id());
drop policy if exists campaigns_public_read on public.campaigns;
create policy campaigns_public_read on public.campaigns
  for select to anon, authenticated using (status in ('active','expired'));

-- campaign_songs: owner full; public read when parent campaign public.
drop policy if exists campaign_songs_owner on public.campaign_songs;
create policy campaign_songs_owner on public.campaign_songs
  for all to authenticated
  using (campaign_id in (select id from public.campaigns where artist_id = public.current_artist_id()))
  with check (campaign_id in (select id from public.campaigns where artist_id = public.current_artist_id()));
drop policy if exists campaign_songs_public_read on public.campaign_songs;
create policy campaign_songs_public_read on public.campaign_songs
  for select to anon, authenticated
  using (campaign_id in (select id from public.campaigns where status in ('active','expired')));

-- campaign_goals: owner full; public read when parent campaign public.
drop policy if exists campaign_goals_owner on public.campaign_goals;
create policy campaign_goals_owner on public.campaign_goals
  for all to authenticated
  using (campaign_id in (select id from public.campaigns where artist_id = public.current_artist_id()))
  with check (campaign_id in (select id from public.campaigns where artist_id = public.current_artist_id()));
drop policy if exists campaign_goals_public_read on public.campaign_goals;
create policy campaign_goals_public_read on public.campaign_goals
  for select to anon, authenticated
  using (campaign_id in (select id from public.campaigns where status in ('active','expired')));

-- campaign_participation: the participating player owns their rows.
drop policy if exists campaign_participation_owner on public.campaign_participation;
create policy campaign_participation_owner on public.campaign_participation
  for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- token_accounts, token_transactions, purchase_transactions,
-- purchase_entitlements: service-role only.

-- player_song_unlocks: owner may read; writes are service-role (entitlement
-- granted server-side after atomic token spend).
drop policy if exists player_song_unlocks_owner_read on public.player_song_unlocks;
create policy player_song_unlocks_owner_read on public.player_song_unlocks
  for select to authenticated using (user_id = auth.uid());

-- gameplay_sessions: owner read; writes service-role (SPEC §16 integrity).
drop policy if exists gameplay_sessions_owner_read on public.gameplay_sessions;
create policy gameplay_sessions_owner_read on public.gameplay_sessions
  for select to authenticated using (user_id = auth.uid());

-- score_submissions: owner read; writes service-role (server recomputes).
drop policy if exists score_submissions_owner_read on public.score_submissions;
create policy score_submissions_owner_read on public.score_submissions
  for select to authenticated using (user_id = auth.uid());

-- leaderboard_entries: public read (public leaderboards); writes service-role.
drop policy if exists leaderboard_entries_public_read on public.leaderboard_entries;
create policy leaderboard_entries_public_read on public.leaderboard_entries
  for select to anon, authenticated using (true);

-- player_progression: owner read + public read (public player profiles).
drop policy if exists player_progression_public_read on public.player_progression;
create policy player_progression_public_read on public.player_progression
  for select to anon, authenticated using (true);

-- achievements: public catalog read.
drop policy if exists achievements_public_read on public.achievements;
create policy achievements_public_read on public.achievements
  for select to anon, authenticated using (true);

-- player_achievements: public read (shown on profiles); writes service-role.
drop policy if exists player_achievements_public_read on public.player_achievements;
create policy player_achievements_public_read on public.player_achievements
  for select to anon, authenticated using (true);

-- analytics_events, analytics_aggregates: service-role only.

-- external_links: public read; owner (artist) writes for their song/artist links.
drop policy if exists external_links_public_read on public.external_links;
create policy external_links_public_read on public.external_links
  for select to anon, authenticated using (true);
drop policy if exists external_links_owner_write on public.external_links;
create policy external_links_owner_write on public.external_links
  for all to authenticated
  using (
    (owner_type = 'artist' and owner_id = public.current_artist_id())
    or (owner_type = 'song' and owner_id in
         (select id from public.songs where artist_id = public.current_artist_id()))
  )
  with check (
    (owner_type = 'artist' and owner_id = public.current_artist_id())
    or (owner_type = 'song' and owner_id in
         (select id from public.songs where artist_id = public.current_artist_id()))
  );

-- reports: any authenticated user may file; only admins/service read.
drop policy if exists reports_insert_own on public.reports;
create policy reports_insert_own on public.reports
  for insert to authenticated with check (reporter_id = auth.uid());
drop policy if exists reports_admin_read on public.reports;
create policy reports_admin_read on public.reports
  for select to authenticated using (public.is_admin());

-- copyright_requests: public intake (even anonymous); only admins read.
drop policy if exists copyright_requests_public_insert on public.copyright_requests;
create policy copyright_requests_public_insert on public.copyright_requests
  for insert to anon, authenticated with check (true);
drop policy if exists copyright_requests_admin_read on public.copyright_requests;
create policy copyright_requests_admin_read on public.copyright_requests
  for select to authenticated using (public.is_admin());

-- moderation_actions: admins read; writes service-role.
drop policy if exists moderation_actions_admin_read on public.moderation_actions;
create policy moderation_actions_admin_read on public.moderation_actions
  for select to authenticated using (public.is_admin());

-- token_products / free_grant_definitions: public read of active rows.
drop policy if exists token_products_public_read on public.token_products;
create policy token_products_public_read on public.token_products
  for select to anon, authenticated using (active = true);
drop policy if exists free_grant_definitions_public_read on public.free_grant_definitions;
create policy free_grant_definitions_public_read on public.free_grant_definitions
  for select to anon, authenticated using (active = true);

-- --- View grants (public read surfaces) -------------------------------------
-- public_profiles runs with the view owner's rights, bypassing profiles RLS to
-- expose only the narrowed public columns.
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    grant select on public.public_profiles to anon;
  end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then
    grant select on public.public_profiles to authenticated;
  end if;
end;
$$;
