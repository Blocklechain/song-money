-- =============================================================================
-- song.money Rhythm — 0009_campaigns_analytics.sql
-- Phase-6 artist campaign platform & analytics (SPEC §11, §12, §21 Phase 6).
--
-- Owned by the Phase-6 backend-foundation agent. ONLY genuinely-new structure
-- lives here: the campaign/analytics TABLES already exist in 0001 (campaigns,
-- campaign_songs, campaign_goals, campaign_participation, analytics_events,
-- analytics_aggregates) with RLS in 0002 — this migration does NOT recreate them.
-- It adds:
--   * campaigns.status             + 'archived' (SPEC §11 read-only retired state)
--   * campaigns.free_unlock_*       the free-unlock WINDOW (SPEC §11)
--   * campaign_songs.visualizer_override  per-song visualizer override (SPEC §11)
--   * featured_placement_requests   artist REQUESTS admin featuring (SPEC §11)
--   * analytics_events.event_type   aligned to the canonical @songmoney/contracts
--                                   AnalyticsEventKind (single source of truth)
--   * publish_campaign(...)         atomic create/publish/schedule RPC
--   * sweep_campaign_statuses(now)  persist derived status (no cron — SPEC §11)
--   * aggregate_analytics(day)      async aggregation roll-up (SPEC §20)
--
-- SERVER IS THE SOLE AUTHORITY: the three RPCs are SECURITY DEFINER in the
-- 0006/0007/0008 style — EXECUTE revoked from public, granted to service_role
-- only. Every statement is idempotent (IF NOT EXISTS / CREATE OR REPLACE /
-- guarded). RLS: public read only for active/expired campaign data (per §11);
-- all writes service-role only; raw analytics_events stay service-role only.
-- Depends on: 0001 (tables), 0002 (RLS baseline + current_artist_id()), 0008.
-- =============================================================================

-- =============================================================================
-- 1. campaigns — 'archived' lifecycle + free-unlock window columns (SPEC §11)
-- =============================================================================
alter table public.campaigns drop constraint if exists campaigns_status_check;
alter table public.campaigns
  add constraint campaigns_status_check
  check (status in ('draft','scheduled','active','expired','archived'));

alter table public.campaigns add column if not exists free_unlock_starts_at timestamptz;
alter table public.campaigns add column if not exists free_unlock_ends_at   timestamptz;
alter table public.campaigns drop constraint if exists campaigns_free_unlock_window_ck;
alter table public.campaigns
  add constraint campaigns_free_unlock_window_ck
  check (free_unlock_starts_at is null or free_unlock_ends_at is null
         or free_unlock_ends_at >= free_unlock_starts_at);

-- =============================================================================
-- 2. campaign_songs — per-song visualizer override (SPEC §11 Advanced Console)
-- =============================================================================
-- A partial VisualizerConfig json: { mode?, intensity?, palette? }. Null → inherit
-- the campaign default, then the song's own setting. Shape owned by the contract
-- CampaignSongVisualizerOverride; stored opaque here.
alter table public.campaign_songs add column if not exists visualizer_override jsonb;

-- =============================================================================
-- 3. featured_placement_requests — artist asks, admin decides (SPEC §11)
-- =============================================================================
-- Featured placement is admin-curated: `campaigns.featured` only ever flips via
-- an admin approval here (the admin module write is service-role). An artist may
-- read their own requests; writes are service-role only.
create table if not exists public.featured_placement_requests (
  id            uuid primary key default gen_random_uuid(),
  campaign_id   uuid not null references public.campaigns (id) on delete cascade,
  artist_id     uuid not null references public.artist_profiles (id) on delete cascade,
  status        text not null default 'pending' check (status in ('pending','approved','rejected')),
  note          text check (note is null or char_length(note) <= 2000),
  decision_note text check (decision_note is null or char_length(decision_note) <= 2000),
  requested_at  timestamptz not null default now(),
  decided_at    timestamptz,
  decided_by    uuid references public.profiles (id) on delete set null
);
create index if not exists featured_placement_requests_campaign_idx
  on public.featured_placement_requests (campaign_id, requested_at desc);
create index if not exists featured_placement_requests_pending_idx
  on public.featured_placement_requests (status) where status = 'pending';

-- =============================================================================
-- 4. analytics_events.event_type — align to canonical AnalyticsEventKind
-- =============================================================================
-- The contracts package is the SINGLE source of truth for event kinds; the DB
-- CHECK is realigned to exactly those canonical names. No module emitted events
-- before Phase 6, so replacing the CHECK is safe.
alter table public.analytics_events drop constraint if exists analytics_events_event_type_check;
alter table public.analytics_events
  add constraint analytics_events_event_type_check
  check (event_type in (
    'impression','page_view','song_preview','unlock','play_start','play_complete',
    'repeat_play','spotify_link_click','soundcloud_link_click','profile_view',
    'campaign_participation'));

-- =============================================================================
-- 5. publish_campaign — atomic create/publish/schedule (the campaigns write RPC)
-- =============================================================================
-- Contract (services/api/src/modules/campaigns/store.ts::publishCampaign):
--   p_campaign_id uuid (null = create), p_artist_id uuid, p_title text,
--   p_description text, p_cover_asset_id uuid, p_starts_at/p_ends_at timestamptz,
--   p_visualizer_mode/intensity text, p_visualizer_palette jsonb,
--   p_free_unlock_starts_at/ends_at timestamptz, p_status text,
--   p_songs jsonb [{song_id,position,free_unlock,visualizer_override}],
--   p_goals jsonb [{kind,params,reward_badge}],
--   p_request_featured bool, p_featured_request_note text
--   -> jsonb (the campaign row)
-- Ownership is asserted by the caller (service-role API). The stored `status` is
-- only ever 'draft' / 'active' / 'archived'; scheduled vs active vs expired is
-- DERIVED on read + persisted by sweep_campaign_statuses (SPEC §11). All tracklist
-- + goals are replaced atomically. featured stays false — only admin approval of
-- a request flips it.
create or replace function public.publish_campaign(
  p_campaign_id uuid,
  p_artist_id uuid,
  p_title text,
  p_description text,
  p_cover_asset_id uuid,
  p_starts_at timestamptz,
  p_ends_at timestamptz,
  p_visualizer_mode text,
  p_visualizer_intensity text,
  p_visualizer_palette jsonb,
  p_free_unlock_starts_at timestamptz,
  p_free_unlock_ends_at timestamptz,
  p_status text,
  p_songs jsonb,
  p_goals jsonb,
  p_request_featured boolean,
  p_featured_request_note text
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id   uuid;
  v_song jsonb;
  v_goal jsonb;
  v_row  public.campaigns%rowtype;
begin
  if p_status not in ('draft','active','archived') then
    raise exception 'publish_campaign: invalid stored status %', p_status;
  end if;

  if p_campaign_id is null then
    insert into public.campaigns (
      artist_id, title, description, cover_asset_id, starts_at, ends_at,
      visualizer_mode, visualizer_intensity, visualizer_palette,
      free_unlock_starts_at, free_unlock_ends_at, status, updated_at)
    values (
      p_artist_id, p_title, p_description, p_cover_asset_id, p_starts_at, p_ends_at,
      p_visualizer_mode, p_visualizer_intensity, p_visualizer_palette,
      p_free_unlock_starts_at, p_free_unlock_ends_at, p_status, now())
    returning id into v_id;
  else
    update public.campaigns set
      title = p_title, description = p_description, cover_asset_id = p_cover_asset_id,
      starts_at = p_starts_at, ends_at = p_ends_at,
      visualizer_mode = p_visualizer_mode, visualizer_intensity = p_visualizer_intensity,
      visualizer_palette = p_visualizer_palette,
      free_unlock_starts_at = p_free_unlock_starts_at, free_unlock_ends_at = p_free_unlock_ends_at,
      status = p_status, updated_at = now()
    where id = p_campaign_id and artist_id = p_artist_id
    returning id into v_id;
    if v_id is null then
      raise exception 'publish_campaign: campaign % not found for artist %', p_campaign_id, p_artist_id;
    end if;
  end if;

  -- Replace the tracklist atomically.
  delete from public.campaign_songs where campaign_id = v_id;
  if p_songs is not null then
    for v_song in select * from jsonb_array_elements(p_songs)
    loop
      insert into public.campaign_songs (campaign_id, song_id, position, free_unlock, visualizer_override)
      values (
        v_id, (v_song->>'song_id')::uuid, (v_song->>'position')::int,
        coalesce((v_song->>'free_unlock')::boolean, false),
        v_song->'visualizer_override');
    end loop;
  end if;

  -- Replace the goals atomically.
  delete from public.campaign_goals where campaign_id = v_id;
  if p_goals is not null then
    for v_goal in select * from jsonb_array_elements(p_goals)
    loop
      insert into public.campaign_goals (campaign_id, kind, params, reward_badge)
      values (v_id, v_goal->>'kind', coalesce(v_goal->'params', '{}'::jsonb), nullif(v_goal->>'reward_badge', ''));
    end loop;
  end if;

  -- Optional featured-placement REQUEST (admin still decides; featured stays false).
  if coalesce(p_request_featured, false) then
    insert into public.featured_placement_requests (campaign_id, artist_id, note)
    values (v_id, p_artist_id, nullif(p_featured_request_note, ''));
  end if;

  select * into v_row from public.campaigns where id = v_id;
  return to_jsonb(v_row);
end;
$$;

-- =============================================================================
-- 6. sweep_campaign_statuses — persist the derived status (no cron — SPEC §11)
-- =============================================================================
-- Reads already derive the live status; this keeps the STORED `status` column
-- (which catalog/admin `where status = 'active'` filters read) in step. Only
-- published rows (currently scheduled/active/expired) are swept; draft/archived
-- are terminal/manual and left untouched. Returns the number of rows changed.
create or replace function public.sweep_campaign_statuses(p_now timestamptz default now())
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_updated integer;
begin
  with derived as (
    select id,
      case
        when starts_at is not null and p_now < starts_at then 'scheduled'
        when ends_at   is not null and p_now >= ends_at  then 'expired'
        else 'active'
      end as new_status
    from public.campaigns
    where status in ('scheduled','active','expired')
  )
  update public.campaigns c
     set status = d.new_status, updated_at = now()
    from derived d
   where c.id = d.id and c.status <> d.new_status;
  get diagnostics v_updated = row_count;
  return jsonb_build_object('updated', v_updated);
end;
$$;

-- =============================================================================
-- 7. aggregate_analytics — async roll-up of a UTC day (SPEC §12/§20)
-- =============================================================================
-- Folds raw analytics_events for one UTC day into analytics_aggregates (scope ×
-- metric × day counts). Idempotent: re-running a day overwrites that day's values
-- (ON CONFLICT). The metric names mirror @songmoney/contracts AnalyticsMetricKind
-- / EVENT_KIND_TO_METRIC. Rolls up per song, per campaign, and per artist scope.
-- unique_listeners / completion_rate / average_score are DERIVED at read time
-- (they need distinct-user / cross-metric math), not stored here.
create or replace function public.aggregate_analytics(p_day date)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
  -- Bucket strictly in UTC so the SQL roll-up agrees with the contracts fold
  -- (foldEventsToAggregate / the read path), which bucket on the ISO UTC day.
  -- `p_day::timestamp` is midnight wall-clock with NO zone; `... at time zone
  -- 'UTC'` pins it to UTC (NOT the DB session timezone, which `p_day::timestamptz`
  -- would silently use). e.g. p_day='2026-01-01' → v_lo='2026-01-01T00:00:00Z'.
  v_lo timestamptz := (p_day::timestamp) at time zone 'UTC';
  v_hi timestamptz := ((p_day + 1)::timestamp) at time zone 'UTC';
begin
  -- scope_col → scope label pairs, folded in one pass each.
  with kinds(event_type, metric) as (values
    ('impression','impressions'), ('page_view','page_views'), ('song_preview','preview_plays'),
    ('unlock','unlocks'), ('play_start','gameplay_starts'), ('play_complete','completed_plays'),
    ('repeat_play','repeat_plays'), ('spotify_link_click','spotify_link_clicks'),
    ('soundcloud_link_click','soundcloud_link_clicks'), ('profile_view','profile_views'),
    ('campaign_participation','campaign_participation')
  ),
  rolled as (
    select 'song'::text as scope, e.song_id as scope_id, k.metric, count(*)::bigint as value
      from public.analytics_events e join kinds k on k.event_type = e.event_type
     where e.occurred_at >= v_lo and e.occurred_at < v_hi and e.song_id is not null
     group by e.song_id, k.metric
    union all
    select 'campaign', e.campaign_id, k.metric, count(*)::bigint
      from public.analytics_events e join kinds k on k.event_type = e.event_type
     where e.occurred_at >= v_lo and e.occurred_at < v_hi and e.campaign_id is not null
     group by e.campaign_id, k.metric
    union all
    select 'artist', e.artist_id, k.metric, count(*)::bigint
      from public.analytics_events e join kinds k on k.event_type = e.event_type
     where e.occurred_at >= v_lo and e.occurred_at < v_hi and e.artist_id is not null
     group by e.artist_id, k.metric
  )
  insert into public.analytics_aggregates (scope, scope_id, metric, period, value)
    select scope, scope_id, metric, p_day, value from rolled
  on conflict (scope, scope_id, metric, period) do update set value = excluded.value;
  get diagnostics v_count = row_count;
  return jsonb_build_object('aggregated', v_count, 'day', p_day);
end;
$$;

-- =============================================================================
-- 8. RLS — featured_placement_requests (owner read; writes service-role)
-- =============================================================================
alter table public.featured_placement_requests enable row level security;
drop policy if exists featured_placement_requests_owner_read on public.featured_placement_requests;
create policy featured_placement_requests_owner_read on public.featured_placement_requests
  for select to authenticated
  using (artist_id = public.current_artist_id());
-- No insert/update/delete policy → writes are service-role only (admin decision +
-- the publish_campaign RPC). Raw analytics_events / analytics_aggregates RLS is
-- unchanged (service-role only, from 0002) — raw events are never public.

-- =============================================================================
-- 9. EXECUTE grants: service-role only (SECURITY DEFINER; never anon/authenticated)
-- =============================================================================
do $$
begin
  revoke all on function public.publish_campaign(uuid, uuid, text, text, uuid, timestamptz, timestamptz, text, text, jsonb, timestamptz, timestamptz, text, jsonb, jsonb, boolean, text) from public;
  revoke all on function public.sweep_campaign_statuses(timestamptz) from public;
  revoke all on function public.aggregate_analytics(date) from public;
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.publish_campaign(uuid, uuid, text, text, uuid, timestamptz, timestamptz, text, text, jsonb, timestamptz, timestamptz, text, jsonb, jsonb, boolean, text) to service_role;
    grant execute on function public.sweep_campaign_statuses(timestamptz) to service_role;
    grant execute on function public.aggregate_analytics(date) to service_role;
  end if;
end;
$$;
