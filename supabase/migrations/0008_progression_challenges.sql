-- =============================================================================
-- song.money Rhythm — 0008_progression_challenges.sql
-- Phase-5 progression, achievements & challenges (SPEC §9, §16, §21 Phase 5).
--
-- Owned by the Phase-5 backend-foundation agent. Progression is SERVER-
-- AUTHORITATIVE and granted ONLY on an ACCEPTED ranked submission (SPEC §9/§16)
-- through ONE atomic, idempotent SECURITY DEFINER RPC — the same style as the
-- economy spends (0006) and the ranked write (0007): math is computed in
-- TypeScript (services/api/src/modules/progression/*), the RPC only PERSISTS the
-- precomputed deltas atomically and dedupes by submission_id. EXECUTE is revoked
-- from public and granted to service_role only; every statement is idempotent
-- (CREATE OR REPLACE / IF NOT EXISTS / guarded); new tables enable RLS (public
-- read where progression is public per SPEC §2C; all writes service-role only).
--
-- New tables (genuinely new — player_progression/achievements/player_achievements
-- already exist in 0001):
--   player_progression_totals  cumulative gameplay counters the award engine reads
--   player_song_stars          best star rating per (user, song, difficulty)
--   challenges                 cache of the deterministic daily/weekly instances
--   challenge_progress         per-(user, challenge) progress
--   progression_awards         exactly-once award ledger (idempotency, keyed by submission_id)
--
-- RPC: award_progression(...) — the hook services/api scores → progression calls.
-- Depends on: 0001 (player_progression, achievements, score_submissions, profiles,
-- songs), 0002 (RLS baseline), 0003 (baseline achievements seed).
-- =============================================================================

-- =============================================================================
-- Tables
-- =============================================================================

-- Cumulative gameplay totals per player (drives achievements/challenges + the
-- public profile). Maintained by award_progression from the authoritative,
-- server-recomputed snapshot (SPEC §9/§16). Public read (public profiles §2C).
create table if not exists public.player_progression_totals (
  user_id            uuid primary key references public.profiles (id) on delete cascade,
  songs_played       bigint  not null default 0 check (songs_played >= 0),
  distinct_songs     integer not null default 0 check (distinct_songs >= 0),
  distinct_artists   integer not null default 0 check (distinct_artists >= 0),
  ranked_submissions bigint  not null default 0 check (ranked_submissions >= 0),
  full_combos        integer not null default 0 check (full_combos >= 0),
  perfect_plays      integer not null default 0 check (perfect_plays >= 0),
  s_grades           integer not null default 0 check (s_grades >= 0),
  best_combo         integer not null default 0 check (best_combo >= 0),
  updated_at         timestamptz not null default now()
);

-- Best star rating (0..3) a player has earned on one chart (song × difficulty).
-- Stars reward mastery across the catalog and only ever rise (SPEC §9).
create table if not exists public.player_song_stars (
  user_id     uuid not null references public.profiles (id) on delete cascade,
  song_id     uuid not null references public.songs (id) on delete cascade,
  difficulty  text not null check (difficulty in ('easy','medium','hard')),
  stars       smallint not null default 0 check (stars between 0 and 3),
  updated_at  timestamptz not null default now(),
  primary key (user_id, song_id, difficulty)
);
create index if not exists player_song_stars_user_idx on public.player_song_stars (user_id);

-- Cache of the deterministic daily/weekly challenge instances (SPEC §9). The
-- rotation is pure server-time math (challenges/rotation.ts); this table just
-- backs challenge_progress FK + public reads of the active window.
create table if not exists public.challenges (
  id           text primary key,                 -- `${period_key}:${slug}`
  period       text not null check (period in ('daily','weekly')),
  period_key   text not null,
  kind         text not null,
  title        text not null,
  description  text not null,
  target       integer not null check (target >= 1),
  params       jsonb not null default '{}'::jsonb,
  reward_xp    integer not null default 0 check (reward_xp >= 0),
  reward_badge text null,
  starts_at    timestamptz not null,
  ends_at      timestamptz not null,
  created_at   timestamptz not null default now()
);
create index if not exists challenges_period_window_idx on public.challenges (period, starts_at, ends_at);

-- Per-player challenge progress (SPEC §9 retention). Advanced only by the award
-- hook. `reward_claimed` lets a build agent gate a one-time cosmetic grant.
create table if not exists public.challenge_progress (
  user_id       uuid not null references public.profiles (id) on delete cascade,
  challenge_id  text not null references public.challenges (id) on delete cascade,
  progress      integer not null default 0 check (progress >= 0),
  completed     boolean not null default false,
  completed_at  timestamptz null,
  reward_claimed boolean not null default false,
  updated_at    timestamptz not null default now(),
  primary key (user_id, challenge_id)
);

-- Exactly-once award ledger (SPEC §9/§16). One row per accepted submission; the
-- stored `result` is replayed verbatim for an idempotent re-award. Service-role
-- only (holds no user-readable secrets, but writes/reads are server-only).
create table if not exists public.progression_awards (
  submission_id uuid primary key references public.score_submissions (id) on delete cascade,
  user_id       uuid not null references public.profiles (id) on delete cascade,
  xp_delta      integer not null default 0,
  result        jsonb not null,
  created_at    timestamptz not null default now()
);
create index if not exists progression_awards_user_idx on public.progression_awards (user_id, created_at);

-- =============================================================================
-- award_progression — the atomic, idempotent progression award (the hook)
-- =============================================================================
-- Contract (services/api/src/modules/progression/store.ts::commitAward wires
-- these exact named args):
--   award_progression(
--     p_submission_id uuid, p_user_id uuid, p_song_id uuid, p_difficulty text,
--     p_chart_stars int, p_xp_delta int, p_new_xp bigint, p_new_level int,
--     p_new_rank text, p_stars_delta int, p_new_total_stars int, p_totals jsonb,
--     p_achievement_codes text[], p_challenge_updates jsonb, p_result jsonb)
--   -> jsonb { submission_id uuid, created_at timestamptz, duplicate bool }
--
-- Idempotent: if an award row already exists for p_submission_id, NOTHING is
-- re-applied and the stored result is returned with duplicate=true. XP and stars
-- are applied as DELTAS (so a rare concurrent award for the same user cannot lose
-- a grant); level/rank/totals are set from the authoritative snapshot and self-
-- heal on the next award (single-writer-per-user in practice — SPEC §16). All
-- award math is computed in TypeScript; this RPC never scores.
create or replace function public.award_progression(
  p_submission_id uuid,
  p_user_id uuid,
  p_song_id uuid,
  p_difficulty text,
  p_chart_stars integer,
  p_xp_delta integer,
  p_new_xp bigint,
  p_new_level integer,
  p_new_rank text,
  p_stars_delta integer,
  p_new_total_stars integer,
  p_totals jsonb,
  p_achievement_codes text[],
  p_challenge_updates jsonb,
  p_result jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_created   timestamptz;
  v_existing  jsonb;
  v_upd       jsonb;
begin
  -- Idempotency: claim the submission. ON CONFLICT DO NOTHING makes the ledger
  -- insert the single source of exactly-once truth.
  insert into public.progression_awards (submission_id, user_id, xp_delta, result)
    values (p_submission_id, p_user_id, p_xp_delta, p_result)
  on conflict (submission_id) do nothing
  returning created_at into v_created;

  if v_created is null then
    -- Already awarded: return the stored result untouched (idempotent replay).
    select result, created_at into v_existing, v_created
      from public.progression_awards where submission_id = p_submission_id;
    return jsonb_build_object(
      'submission_id', p_submission_id,
      'created_at', v_created,
      'duplicate', true,
      'result', v_existing
    );
  end if;

  -- 1. Progression snapshot. XP/stars applied as deltas; level/rank/updated from
  --    the authoritative TS snapshot.
  insert into public.player_progression (user_id, xp, level, rank_tier, stars, updated_at)
    values (p_user_id, greatest(p_xp_delta, 0), p_new_level, p_new_rank, greatest(p_stars_delta, 0), now())
  on conflict (user_id) do update
    set xp        = public.player_progression.xp + p_xp_delta,
        stars     = public.player_progression.stars + p_stars_delta,
        level     = p_new_level,
        rank_tier = p_new_rank,
        updated_at = now();

  -- 2. Cumulative totals (absolute snapshot from TS).
  insert into public.player_progression_totals (
    user_id, songs_played, distinct_songs, distinct_artists, ranked_submissions,
    full_combos, perfect_plays, s_grades, best_combo, updated_at)
  values (
    p_user_id,
    coalesce((p_totals->>'songs_played')::bigint, 0),
    coalesce((p_totals->>'distinct_songs')::int, 0),
    coalesce((p_totals->>'distinct_artists')::int, 0),
    coalesce((p_totals->>'ranked_submissions')::bigint, 0),
    coalesce((p_totals->>'full_combos')::int, 0),
    coalesce((p_totals->>'perfect_plays')::int, 0),
    coalesce((p_totals->>'s_grades')::int, 0),
    coalesce((p_totals->>'best_combo')::int, 0),
    now())
  on conflict (user_id) do update
    set songs_played       = excluded.songs_played,
        distinct_songs     = excluded.distinct_songs,
        distinct_artists   = excluded.distinct_artists,
        ranked_submissions = excluded.ranked_submissions,
        full_combos        = excluded.full_combos,
        perfect_plays      = excluded.perfect_plays,
        s_grades           = excluded.s_grades,
        best_combo         = excluded.best_combo,
        updated_at         = now();

  -- 3. Best star rating for this chart (GREATEST is a backstop; TS already maxes).
  insert into public.player_song_stars (user_id, song_id, difficulty, stars, updated_at)
    values (p_user_id, p_song_id, p_difficulty, greatest(p_chart_stars, 0), now())
  on conflict (user_id, song_id, difficulty) do update
    set stars      = greatest(public.player_song_stars.stars, excluded.stars),
        updated_at = now();

  -- 4. Achievement unlocks (permanent; dedupe by PK).
  if p_achievement_codes is not null and array_length(p_achievement_codes, 1) is not null then
    insert into public.player_achievements (user_id, achievement_id, unlocked_at)
      select p_user_id, a.id, now()
        from public.achievements a
       where a.code = any (p_achievement_codes)
    on conflict (user_id, achievement_id) do nothing;
  end if;

  -- 5. Challenge instances + progress (upsert each element of p_challenge_updates).
  if p_challenge_updates is not null then
    for v_upd in select * from jsonb_array_elements(p_challenge_updates)
    loop
      insert into public.challenges (
        id, period, period_key, kind, title, description, target, params,
        reward_xp, reward_badge, starts_at, ends_at)
      values (
        v_upd->>'challenge_id', v_upd->>'period', v_upd->>'period_key', v_upd->>'kind',
        v_upd->>'title', v_upd->>'description', (v_upd->>'target')::int,
        coalesce(v_upd->'params', '{}'::jsonb), coalesce((v_upd->>'reward_xp')::int, 0),
        nullif(v_upd->>'reward_badge', ''),
        (v_upd->>'starts_at')::timestamptz, (v_upd->>'ends_at')::timestamptz)
      on conflict (id) do nothing;

      insert into public.challenge_progress (user_id, challenge_id, progress, completed, completed_at, updated_at)
      values (
        p_user_id, v_upd->>'challenge_id', (v_upd->>'progress')::int,
        coalesce((v_upd->>'completed')::boolean, false),
        case when coalesce((v_upd->>'completed')::boolean, false) then now() else null end,
        now())
      on conflict (user_id, challenge_id) do update
        set progress     = excluded.progress,
            completed     = public.challenge_progress.completed or excluded.completed,
            completed_at  = coalesce(public.challenge_progress.completed_at, excluded.completed_at),
            updated_at    = now();
    end loop;
  end if;

  return jsonb_build_object(
    'submission_id', p_submission_id,
    'created_at', v_created,
    'duplicate', false,
    'result', p_result
  );
end;
$$;

-- =============================================================================
-- Additional Phase-5 achievement catalog (SPEC §9). Mirrors
-- services/api/src/modules/achievements/catalog.ts. Idempotent upsert; the
-- baseline rows (first_play alias as 'first_play'…'first_publish') are seeded in
-- 0003 and refreshed here for title/description drift.
-- =============================================================================
insert into public.achievements (code, title, description, category) values
  ('full_combo_10',       'Combo Machine',       'Land 10 full combos.',                     'skill'),
  ('perfect_10',          'Perfectionist',       'Land 10 perfect plays.',                   'skill'),
  ('s_grade_25',          'Apex',                'Earn 25 S grades.',                        'skill'),
  ('combo_500',           'In The Zone',         'Reach a 500-note combo in a single play.', 'skill'),
  ('discover_10_songs',   'Crate Digger',        'Play 10 different songs.',                  'discovery'),
  ('discover_50_songs',   'Tastemaker',          'Play 50 different songs.',                  'discovery'),
  ('discover_10_artists', 'Scene Explorer',      'Play songs from 10 different artists.',     'discovery'),
  ('songs_100',           'Regular',             'Complete 100 ranked plays.',               'progression'),
  ('level_10',            'Finding Your Rhythm', 'Reach level 10.',                          'progression'),
  ('level_50',            'Seasoned',            'Reach level 50.',                          'progression'),
  ('stars_100',           'Star Collector',      'Earn 100 stars.',                          'progression')
on conflict (code) do update
  set title       = excluded.title,
      description = excluded.description,
      category    = excluded.category;

-- =============================================================================
-- RLS — progression is public (SPEC §2C public profiles); writes service-role.
-- =============================================================================
alter table public.player_progression_totals enable row level security;
alter table public.player_song_stars          enable row level security;
alter table public.challenges                  enable row level security;
alter table public.challenge_progress          enable row level security;
alter table public.progression_awards          enable row level security;

-- player_progression_totals: public read (profiles), writes service-role only.
drop policy if exists player_progression_totals_public_read on public.player_progression_totals;
create policy player_progression_totals_public_read on public.player_progression_totals
  for select to anon, authenticated using (true);

-- player_song_stars: public read (profiles show per-chart stars), writes service-role.
drop policy if exists player_song_stars_public_read on public.player_song_stars;
create policy player_song_stars_public_read on public.player_song_stars
  for select to anon, authenticated using (true);

-- challenges: public read of the active/visible window, writes service-role.
drop policy if exists challenges_public_read on public.challenges;
create policy challenges_public_read on public.challenges
  for select to anon, authenticated using (true);

-- challenge_progress: a user may read only their OWN progress; writes service-role.
drop policy if exists challenge_progress_owner_read on public.challenge_progress;
create policy challenge_progress_owner_read on public.challenge_progress
  for select to authenticated using (user_id = auth.uid());

-- progression_awards: NO anon/authenticated policy → service-role only.

-- =============================================================================
-- EXECUTE grants: service-role only (SECURITY DEFINER; never anon/authenticated)
-- =============================================================================
do $$
begin
  revoke all on function public.award_progression(uuid, uuid, uuid, text, integer, integer, bigint, integer, text, integer, integer, jsonb, text[], jsonb, jsonb) from public;
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.award_progression(uuid, uuid, uuid, text, integer, integer, bigint, integer, text, integer, integer, jsonb, text[], jsonb, jsonb) to service_role;
  end if;
end;
$$;
