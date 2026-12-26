-- =============================================================================
-- song.money — 0011_world_tour.sql
-- World Tour board meta — server foundation (docs/design/world-tour-meta.md §4).
--
-- The board meta wraps the existing rhythm game: players spend ENERGY (Encores)
-- to move around a 3D city board; landing on a venue triggers a gig (the normal
-- ranked rhythm game); the server-verified score pays out Rep + bonus Encores +
-- chests; clearing a city's headliner lets the player travel to the next board.
--
-- SERVER-AUTHORITATIVE, same stance as scores/economy/progression (0006/0007/0008):
--   * Energy regen is TIME-ACCRUED from the SERVER clock (never the client's) —
--     the one place SQL does time math, exactly like rate_limit_consume.
--   * Every value-moving effect (Rep, bonus Encores, chest odds, token grants) is
--     computed in TypeScript (services/api/src/modules/tour/*) and PERSISTED by an
--     atomic, idempotent SECURITY DEFINER RPC that only writes precomputed deltas
--     and dedupes by an idempotency key — never recomputes value in SQL.
--   * Gig XP/stars still flow through award_progression (0008); the board RPCs
--     NEVER grant XP, so a gig is never double-counted.
--   * Unlock-token chest rewards are written as ordinary token_transactions rows
--     (reason 'adjustment'), so the 0001 ledger trigger + non-negative CHECK stay
--     the single source of balance truth. No change to the 0001 reason CHECK.
--
-- Design decisions locked 2026-12-26 (meta doc §7):
--   * LIGHT-TOUCH energy — gates board MOVES only; catalog free-play is un-gated.
--   * Gig win → score + XP + Rep, unlock tokens only via chests.
--   * Async PvP-lite ships in v1 — its tables land here (features build in Phase G).
--
-- Idempotent throughout (CREATE OR REPLACE / IF NOT EXISTS / guarded grants),
-- consistent with 0001–0010. New tables enable RLS; EXECUTE on every RPC is
-- revoked from public and granted to service_role only.
-- Depends on: 0001 (profiles, songs, token_accounts/transactions + trigger),
-- 0002 (RLS baseline), 0008 (progression — gig XP path).
-- =============================================================================

-- =============================================================================
-- Tables
-- =============================================================================

-- --- Board templates: data-driven city definitions (public read) -------------
-- One row per city/board. `tiles` is the ordered tile list the client renders
-- identically from `rng_seed`; `reward_table` drives chest odds/payouts (read by
-- the TS reward math, never by SQL). New cities ship as data, not client code.
create table if not exists public.tour_board_templates (
  id               text primary key check (char_length(id) between 1 and 64),
  name             text not null check (char_length(name) between 1 and 120),
  tier             integer not null default 1 check (tier >= 1),
  min_level        integer not null default 1 check (min_level >= 1),
  theme            jsonb not null default '{}'::jsonb,   -- palette, music bed id, vfx
  tiles            jsonb not null default '[]'::jsonb,   -- ordered [{type, params}]
  milestone_target integer not null default 100 check (milestone_target >= 1),
  reward_table     jsonb not null default '{}'::jsonb,
  active           boolean not null default true,
  created_at       timestamptz not null default now()
);
create index if not exists tour_board_templates_active_idx
  on public.tour_board_templates (active, tier);

-- --- Energy (Encores): per-player, time-accrued from the SERVER clock ---------
-- `encores` is the balance AS OF `last_accrual`; the live value is derived by
-- tour_energy_accrue() = min(cap, encores + floor((now()-last_accrual)/regen_seconds)).
-- When below cap the clock advances by whole regen steps (remainder preserved);
-- at cap the clock resets to now() so energy never banks past the cap.
create table if not exists public.tour_energy (
  user_id       uuid primary key references public.profiles (id) on delete cascade,
  encores       integer not null default 30 check (encores >= 0),
  cap           integer not null default 30 check (cap >= 1),
  regen_seconds integer not null default 360 check (regen_seconds >= 1), -- +1 / 6 min
  last_accrual  timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

-- --- Board state: per-player position + Rep + milestone progress --------------
create table if not exists public.tour_board_state (
  user_id           uuid primary key references public.profiles (id) on delete cascade,
  city_id           text not null references public.tour_board_templates (id),
  position          integer not null default 0 check (position >= 0),
  rep               integer not null default 0 check (rep >= 0),
  milestones_claimed integer not null default 0 check (milestones_claimed >= 0),
  headliner_cleared boolean not null default false,
  cities_cleared    integer not null default 0 check (cities_cleared >= 0),
  rng_seed          bigint not null default 0,
  updated_at        timestamptz not null default now()
);

-- --- Reward ledger: append-only, idempotent (one row per board payout) --------
-- The exactly-once record of every Rep/Encore/token payout the board grants.
-- `result` is replayed verbatim on a duplicate key (idempotent re-award), same
-- pattern as progression_awards (0008). Service-role only.
create table if not exists public.tour_reward_ledger (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references public.profiles (id) on delete cascade,
  kind            text not null check (kind in ('gig','chest','milestone','move_bonus','coop')),
  idempotency_key text not null check (char_length(idempotency_key) between 1 and 160),
  rep_delta       integer not null default 0,
  xp_delta        integer not null default 0,   -- informational; XP is applied via award_progression
  encore_delta    integer not null default 0,
  token_grants    jsonb not null default '[]'::jsonb,
  reference_id    uuid,
  result          jsonb not null default '{}'::jsonb,
  created_at      timestamptz not null default now(),
  constraint tour_reward_ledger_idem_uq unique (idempotency_key)
);
create index if not exists tour_reward_ledger_user_idx
  on public.tour_reward_ledger (user_id, created_at);

-- --- Chests: earned on the board, opened later (disclosed odds, server RNG) ---
create table if not exists public.tour_chests (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.profiles (id) on delete cascade,
  city_id       text references public.tour_board_templates (id),
  tier          text not null default 'common' check (tier in ('common','rare','epic','headliner')),
  source        text not null check (char_length(source) between 1 and 64),
  opened        boolean not null default false,
  opened_result jsonb,
  created_at    timestamptz not null default now(),
  opened_at     timestamptz
);
create index if not exists tour_chests_user_open_idx
  on public.tour_chests (user_id, opened, created_at);

-- --- PvP-lite (v1): leave-a-challenge on a venue ------------------------------
-- A player records a run on a song and leaves it as a challenge; friends try to
-- beat the score (a "ghost race"). Scores are server-verified submissions.
create table if not exists public.tour_challenges (
  id           uuid primary key default gen_random_uuid(),
  owner_id     uuid not null references public.profiles (id) on delete cascade,
  song_id      uuid not null references public.songs (id) on delete cascade,
  difficulty   text not null check (difficulty in ('easy','medium','hard')),
  city_id      text references public.tour_board_templates (id),
  score        bigint not null check (score >= 0),
  grade        text not null check (grade in ('S','A','B','C','D','F')),
  submission_id uuid,            -- the server-verified score this came from
  created_at   timestamptz not null default now(),
  expires_at   timestamptz
);
create index if not exists tour_challenges_owner_idx on public.tour_challenges (owner_id, created_at);
create index if not exists tour_challenges_song_idx  on public.tour_challenges (song_id, created_at);

-- Best attempt per (challenge, user); `won` iff it beat the owner's score.
create table if not exists public.tour_challenge_attempts (
  challenge_id  uuid not null references public.tour_challenges (id) on delete cascade,
  user_id       uuid not null references public.profiles (id) on delete cascade,
  score         bigint not null default 0 check (score >= 0),
  grade         text not null default 'F' check (grade in ('S','A','B','C','D','F')),
  won           boolean not null default false,
  submission_id uuid,
  updated_at    timestamptz not null default now(),
  constraint tour_challenge_attempts_pk primary key (challenge_id, user_id)
);

-- --- PvP-lite (v1): shared co-op community meters (seasonal) ------------------
create table if not exists public.tour_coop_events (
  id          text primary key check (char_length(id) between 1 and 64),
  name        text not null check (char_length(name) between 1 and 120),
  target      bigint not null check (target >= 1),
  progress    bigint not null default 0 check (progress >= 0),
  reward      jsonb not null default '{}'::jsonb,
  starts_at   timestamptz not null default now(),
  ends_at     timestamptz,
  active      boolean not null default true,
  updated_at  timestamptz not null default now()
);

create table if not exists public.tour_coop_contributions (
  event_id     text not null references public.tour_coop_events (id) on delete cascade,
  user_id      uuid not null references public.profiles (id) on delete cascade,
  contribution bigint not null default 0 check (contribution >= 0),
  updated_at   timestamptz not null default now(),
  constraint tour_coop_contributions_pk primary key (event_id, user_id)
);

-- =============================================================================
-- Energy accrual (server-clock time math; the one SQL-side computation)
-- =============================================================================

-- Accrue a player's Encores to NOW() and persist, returning the current row.
-- Creates the energy row on first touch (defaults: 30 cap, +1 / 6 min).
create or replace function public.tour_energy_accrue(p_user_id uuid)
returns public.tour_energy
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row     public.tour_energy;
  v_elapsed integer;
  v_gained  integer;
begin
  insert into public.tour_energy (user_id)
    values (p_user_id)
  on conflict (user_id) do nothing;

  -- Lock the row so concurrent moves serialize on accrual + spend.
  select * into v_row from public.tour_energy where user_id = p_user_id for update;

  if v_row.encores >= v_row.cap then
    -- Already at/over cap: pause regen (reset the clock), clamp to cap.
    update public.tour_energy
      set encores = least(encores, cap), last_accrual = now(), updated_at = now()
      where user_id = p_user_id
      returning * into v_row;
    return v_row;
  end if;

  v_elapsed := floor(extract(epoch from (now() - v_row.last_accrual)))::integer;
  v_gained  := floor(v_elapsed / v_row.regen_seconds)::integer;

  if v_gained <= 0 then
    return v_row;  -- nothing accrued yet
  end if;

  if v_row.encores + v_gained >= v_row.cap then
    -- Reaches cap: clamp and reset the clock to now().
    update public.tour_energy
      set encores = cap, last_accrual = now(), updated_at = now()
      where user_id = p_user_id
      returning * into v_row;
  else
    -- Below cap: add whole steps, advance the clock by consumed steps (keep remainder).
    update public.tour_energy
      set encores = encores + v_gained,
          last_accrual = last_accrual + make_interval(secs => v_gained * v_row.regen_seconds),
          updated_at = now()
      where user_id = p_user_id
      returning * into v_row;
  end if;

  return v_row;
end;
$$;

-- Public snapshot of a player's live energy, incl. when the next +1 / full cap land.
create or replace function public.tour_energy_snapshot(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row     public.tour_energy;
  v_next    timestamptz;
  v_full    timestamptz;
begin
  v_row := public.tour_energy_accrue(p_user_id);
  if v_row.encores >= v_row.cap then
    v_next := null; v_full := null;
  else
    v_next := v_row.last_accrual + make_interval(secs => v_row.regen_seconds);
    v_full := v_row.last_accrual + make_interval(secs => (v_row.cap - v_row.encores) * v_row.regen_seconds);
  end if;
  return jsonb_build_object(
    'encores', v_row.encores,
    'cap', v_row.cap,
    'regen_seconds', v_row.regen_seconds,
    'next_at', v_next,
    'full_at', v_full,
    'updated_at', v_row.updated_at
  );
end;
$$;

-- =============================================================================
-- RPCs — the board loop. Math is computed in TS; these PERSIST + dedupe.
-- =============================================================================

-- tour_sync: bootstrap + read. Ensures energy + board-state rows exist (placing
-- the player in the lowest-tier active city on first touch) and returns both,
-- plus any unopened chests. Read-mostly; the only writes are first-touch inserts.
create or replace function public.tour_sync(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_energy jsonb;
  v_state  public.tour_board_state;
  v_start  text;
begin
  v_energy := public.tour_energy_snapshot(p_user_id);

  if not exists (select 1 from public.tour_board_state where user_id = p_user_id) then
    select id into v_start from public.tour_board_templates
      where active order by tier asc, created_at asc limit 1;
    if v_start is not null then
      -- 28-bit seed: deterministic per (user, city) and small enough to be an
      -- EXACT JS integer, so client and server compute identical board rolls.
      insert into public.tour_board_state (user_id, city_id, rng_seed)
        values (p_user_id, v_start,
                ('x' || substr(md5(p_user_id::text || v_start), 1, 7))::bit(28)::bigint)
      on conflict (user_id) do nothing;
    end if;
  end if;

  select * into v_state from public.tour_board_state where user_id = p_user_id;

  return jsonb_build_object(
    'energy', v_energy,
    'board', case when v_state.user_id is null then null else jsonb_build_object(
      'city_id', v_state.city_id,
      'position', v_state.position,
      'rep', v_state.rep,
      'milestones_claimed', v_state.milestones_claimed,
      'headliner_cleared', v_state.headliner_cleared,
      'cities_cleared', v_state.cities_cleared,
      'rng_seed', v_state.rng_seed,
      'updated_at', v_state.updated_at
    ) end,
    'chests', coalesce((
      select jsonb_agg(jsonb_build_object('id', id, 'city_id', city_id, 'tier', tier, 'source', source, 'created_at', created_at)
             order by created_at)
      from public.tour_chests where user_id = p_user_id and not opened
    ), '[]'::jsonb)
  );
end;
$$;

-- tour_spend_energy_and_move: accrue, verify >= cost, debit, set the new position.
-- The roll outcome (steps, landed tile) is computed in TS from (rng_seed, nonce);
-- this RPC verifies energy and persists `p_new_position`. Idempotent by key: a
-- replay returns the stored result without a second debit.
create or replace function public.tour_spend_energy_and_move(
  p_user_id uuid,
  p_cost integer,
  p_new_position integer,
  p_idempotency_key text,
  p_result jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row    public.tour_energy;
  v_state  public.tour_board_state;
  v_dupe   public.tour_reward_ledger;
begin
  if p_cost < 0 then
    raise exception 'tour_move_bad_cost' using errcode = '22023';
  end if;

  -- Idempotent replay: a move is ledgered as a 'move_bonus' row keyed by p_idempotency_key.
  select * into v_dupe from public.tour_reward_ledger where idempotency_key = p_idempotency_key;
  if v_dupe.id is not null then
    return jsonb_build_object('duplicate', true, 'result', v_dupe.result,
                              'energy', public.tour_energy_snapshot(p_user_id));
  end if;

  v_row := public.tour_energy_accrue(p_user_id);  -- row is locked FOR UPDATE

  if v_row.encores < p_cost then
    raise exception 'tour_insufficient_energy' using errcode = 'P0001',
      detail = format('have %s need %s', v_row.encores, p_cost);
  end if;

  update public.tour_energy
    set encores = encores - p_cost,
        -- spending from a full bar restarts the regen clock
        last_accrual = case when encores >= cap then now() else last_accrual end,
        updated_at = now()
    where user_id = p_user_id
    returning * into v_row;

  update public.tour_board_state
    set position = p_new_position, updated_at = now()
    where user_id = p_user_id
    returning * into v_state;
  if v_state.user_id is null then
    raise exception 'tour_no_board_state' using errcode = 'P0002';
  end if;

  insert into public.tour_reward_ledger (user_id, kind, idempotency_key, encore_delta, result)
    values (p_user_id, 'move_bonus', p_idempotency_key, -p_cost, p_result);

  return jsonb_build_object(
    'duplicate', false,
    'energy', jsonb_build_object('encores', v_row.encores, 'cap', v_row.cap,
                                 'regen_seconds', v_row.regen_seconds),
    'position', v_state.position,
    'result', p_result
  );
end;
$$;

-- tour_resolve_gig: persist a gig's BOARD reward (Rep + bonus Encores + unlock-token
-- grants + an optional chest) atomically and idempotently. XP/stars are NOT touched
-- here — they flow through award_progression on the same submission, so a gig is
-- never double-counted. Dedupe by p_idempotency_key (derive it from submission_id).
create or replace function public.tour_resolve_gig(
  p_user_id uuid,
  p_idempotency_key text,
  p_submission_id uuid,
  p_rep_delta integer,
  p_encore_delta integer,
  p_unlock_tokens integer,
  p_chest_tier text,
  p_city_id text,
  p_result jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_dupe    public.tour_reward_ledger;
  v_state   public.tour_board_state;
  v_energy  public.tour_energy;
  v_chest   uuid;
  v_grants  jsonb := '[]'::jsonb;
begin
  select * into v_dupe from public.tour_reward_ledger where idempotency_key = p_idempotency_key;
  if v_dupe.id is not null then
    return jsonb_build_object('duplicate', true, 'result', v_dupe.result);
  end if;

  -- Rep → board milestone meter.
  update public.tour_board_state
    set rep = rep + greatest(p_rep_delta, 0), updated_at = now()
    where user_id = p_user_id
    returning * into v_state;

  -- Bonus Encores (skill offsets the wall; clamp to cap via accrue+add).
  if p_encore_delta <> 0 then
    v_energy := public.tour_energy_accrue(p_user_id);
    update public.tour_energy
      set encores = least(cap, greatest(0, encores + p_encore_delta)), updated_at = now()
      where user_id = p_user_id;
  end if;

  -- Unlock-token grant → ordinary token_transactions row (0001 trigger keeps balance truth).
  if p_unlock_tokens > 0 then
    insert into public.token_transactions (user_id, kind, source, reason, delta, idempotency_key, reference_id)
      values (p_user_id, 'unlock', 'free', 'adjustment', p_unlock_tokens,
              'tour_gig_tokens:' || p_idempotency_key, p_submission_id);
    v_grants := jsonb_build_array(jsonb_build_object('kind', 'unlock', 'amount', p_unlock_tokens));
  end if;

  -- Optional chest (opened later via tour_open_chest).
  if p_chest_tier is not null then
    insert into public.tour_chests (user_id, city_id, tier, source)
      values (p_user_id, p_city_id, p_chest_tier, 'gig:' || p_submission_id::text)
      returning id into v_chest;
  end if;

  insert into public.tour_reward_ledger
    (user_id, kind, idempotency_key, rep_delta, encore_delta, token_grants, reference_id, result)
    values (p_user_id, 'gig', p_idempotency_key, greatest(p_rep_delta, 0),
            coalesce(p_encore_delta, 0), v_grants, p_submission_id, p_result);

  return jsonb_build_object(
    'duplicate', false,
    'rep', v_state.rep,
    'chest_id', v_chest,
    'token_grants', v_grants,
    'result', p_result
  );
end;
$$;

-- tour_open_chest: mark a chest opened (exactly once) and apply its precomputed
-- contents (Encores + unlock tokens). Chest contents are rolled by server-side TS
-- (disclosed odds, server RNG) and passed in as p_result + the deltas.
create or replace function public.tour_open_chest(
  p_user_id uuid,
  p_chest_id uuid,
  p_encore_delta integer,
  p_unlock_tokens integer,
  p_result jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_opened boolean;
begin
  -- Claim the chest atomically; only the first open proceeds.
  update public.tour_chests
    set opened = true, opened_result = p_result, opened_at = now()
    where id = p_chest_id and user_id = p_user_id and not opened;

  if not found then
    -- Either already opened (return stored result) or not the owner's chest.
    select opened, opened_result into v_opened, p_result
      from public.tour_chests where id = p_chest_id and user_id = p_user_id;
    if v_opened is null then
      raise exception 'tour_chest_not_found' using errcode = 'P0002';
    end if;
    return jsonb_build_object('duplicate', true, 'result', p_result);
  end if;

  if p_encore_delta <> 0 then
    perform public.tour_energy_accrue(p_user_id);
    update public.tour_energy
      set encores = least(cap, greatest(0, encores + p_encore_delta)), updated_at = now()
      where user_id = p_user_id;
  end if;

  if p_unlock_tokens > 0 then
    insert into public.token_transactions (user_id, kind, source, reason, delta, idempotency_key, reference_id)
      values (p_user_id, 'unlock', 'free', 'adjustment', p_unlock_tokens,
              'tour_chest_tokens:' || p_chest_id::text, p_chest_id);
  end if;

  insert into public.tour_reward_ledger
    (user_id, kind, idempotency_key, encore_delta, token_grants, reference_id, result)
    values (p_user_id, 'chest', 'tour_chest:' || p_chest_id::text, coalesce(p_encore_delta, 0),
            case when p_unlock_tokens > 0
                 then jsonb_build_array(jsonb_build_object('kind','unlock','amount',p_unlock_tokens))
                 else '[]'::jsonb end,
            p_chest_id, p_result)
  on conflict (idempotency_key) do nothing;

  return jsonb_build_object('duplicate', false, 'result', p_result);
end;
$$;

-- tour_claim_milestone: claim the Nth milestone chest once Rep crosses its
-- threshold. Dedupe by (user, city, index) encoded in the idempotency key.
create or replace function public.tour_claim_milestone(
  p_user_id uuid,
  p_milestone_index integer,
  p_required_rep integer,
  p_idempotency_key text,
  p_chest_tier text,
  p_city_id text,
  p_result jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_state public.tour_board_state;
  v_dupe  public.tour_reward_ledger;
  v_chest uuid;
begin
  select * into v_dupe from public.tour_reward_ledger where idempotency_key = p_idempotency_key;
  if v_dupe.id is not null then
    return jsonb_build_object('duplicate', true, 'result', v_dupe.result);
  end if;

  select * into v_state from public.tour_board_state where user_id = p_user_id for update;
  if v_state.user_id is null then
    raise exception 'tour_no_board_state' using errcode = 'P0002';
  end if;
  if v_state.rep < p_required_rep then
    raise exception 'tour_milestone_locked' using errcode = 'P0001',
      detail = format('rep %s < required %s', v_state.rep, p_required_rep);
  end if;

  insert into public.tour_chests (user_id, city_id, tier, source)
    values (p_user_id, p_city_id, coalesce(p_chest_tier, 'rare'),
            'milestone:' || p_milestone_index::text)
    returning id into v_chest;

  update public.tour_board_state
    set milestones_claimed = greatest(milestones_claimed, p_milestone_index), updated_at = now()
    where user_id = p_user_id;

  insert into public.tour_reward_ledger (user_id, kind, idempotency_key, reference_id, result)
    values (p_user_id, 'milestone', p_idempotency_key, v_chest, p_result);

  return jsonb_build_object('duplicate', false, 'chest_id', v_chest, 'result', p_result);
end;
$$;

-- tour_travel_city: advance to the next city once the headliner is cleared.
-- Resets position/Rep/milestones for the new board; increments cities_cleared.
create or replace function public.tour_travel_city(
  p_user_id uuid,
  p_next_city_id text,
  p_rng_seed bigint,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_state public.tour_board_state;
  v_dupe  public.tour_reward_ledger;
begin
  select * into v_dupe from public.tour_reward_ledger where idempotency_key = p_idempotency_key;
  if v_dupe.id is not null then
    return jsonb_build_object('duplicate', true, 'result', v_dupe.result);
  end if;

  if not exists (select 1 from public.tour_board_templates where id = p_next_city_id and active) then
    raise exception 'tour_city_not_found' using errcode = 'P0002';
  end if;

  select * into v_state from public.tour_board_state where user_id = p_user_id for update;
  if v_state.user_id is null then
    raise exception 'tour_no_board_state' using errcode = 'P0002';
  end if;
  if not v_state.headliner_cleared then
    raise exception 'tour_headliner_not_cleared' using errcode = 'P0001';
  end if;

  update public.tour_board_state
    set city_id = p_next_city_id, position = 0, rep = 0, milestones_claimed = 0,
        headliner_cleared = false, cities_cleared = cities_cleared + 1,
        rng_seed = p_rng_seed, updated_at = now()
    where user_id = p_user_id
    returning * into v_state;

  insert into public.tour_reward_ledger (user_id, kind, idempotency_key, result)
    values (p_user_id, 'milestone', p_idempotency_key,
            jsonb_build_object('traveled_to', p_next_city_id, 'cities_cleared', v_state.cities_cleared));

  return jsonb_build_object('duplicate', false, 'city_id', v_state.city_id,
                            'cities_cleared', v_state.cities_cleared);
end;
$$;

-- tour_clear_headliner: mark the current city's headliner beaten (gate for travel).
-- Called by the gig-resolution path when the landed tile is the headliner and the
-- grade clears it (threshold decided in TS). Idempotent (no-op if already cleared).
create or replace function public.tour_clear_headliner(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare v_state public.tour_board_state;
begin
  update public.tour_board_state
    set headliner_cleared = true, updated_at = now()
    where user_id = p_user_id and not headliner_cleared
    returning * into v_state;
  return jsonb_build_object('headliner_cleared', true,
                            'city_id', (select city_id from public.tour_board_state where user_id = p_user_id));
end;
$$;

-- =============================================================================
-- PvP-lite RPCs (v1 tables; features build in Phase G)
-- =============================================================================

-- Post a challenge from a server-verified run (owner leaves a score to beat).
create or replace function public.tour_post_challenge(
  p_owner_id uuid, p_song_id uuid, p_difficulty text, p_city_id text,
  p_score bigint, p_grade text, p_submission_id uuid, p_expires_at timestamptz
) returns uuid
language plpgsql security definer set search_path = public
as $$
declare v_id uuid;
begin
  insert into public.tour_challenges (owner_id, song_id, difficulty, city_id, score, grade, submission_id, expires_at)
    values (p_owner_id, p_song_id, p_difficulty, p_city_id, p_score, p_grade, p_submission_id, p_expires_at)
    returning id into v_id;
  return v_id;
end;
$$;

-- Record an attempt (ghost race); keep the player's best, flag a win vs the owner.
create or replace function public.tour_record_attempt(
  p_challenge_id uuid, p_user_id uuid, p_score bigint, p_grade text, p_submission_id uuid
) returns jsonb
language plpgsql security definer set search_path = public
as $$
declare v_target bigint; v_won boolean;
begin
  select score into v_target from public.tour_challenges where id = p_challenge_id;
  if v_target is null then
    raise exception 'tour_challenge_not_found' using errcode = 'P0002';
  end if;
  v_won := p_score >= v_target;
  insert into public.tour_challenge_attempts (challenge_id, user_id, score, grade, won, submission_id, updated_at)
    values (p_challenge_id, p_user_id, p_score, p_grade, v_won, p_submission_id, now())
  on conflict (challenge_id, user_id) do update
    set score = greatest(public.tour_challenge_attempts.score, excluded.score),
        grade = case when excluded.score >= public.tour_challenge_attempts.score then excluded.grade
                     else public.tour_challenge_attempts.grade end,
        won = public.tour_challenge_attempts.won or excluded.won,
        submission_id = case when excluded.score >= public.tour_challenge_attempts.score
                             then excluded.submission_id else public.tour_challenge_attempts.submission_id end,
        updated_at = now();
  return jsonb_build_object('won', v_won, 'target', v_target, 'score', p_score);
end;
$$;

-- Contribute to a co-op community meter atomically.
create or replace function public.tour_contribute_coop(
  p_event_id text, p_user_id uuid, p_amount bigint
) returns jsonb
language plpgsql security definer set search_path = public
as $$
declare v_progress bigint; v_target bigint;
begin
  if p_amount <= 0 then
    raise exception 'tour_coop_bad_amount' using errcode = '22023';
  end if;
  update public.tour_coop_events
    set progress = progress + p_amount, updated_at = now()
    where id = p_event_id and active and (ends_at is null or ends_at > now())
    returning progress, target into v_progress, v_target;
  if v_progress is null then
    raise exception 'tour_coop_inactive' using errcode = 'P0002';
  end if;
  insert into public.tour_coop_contributions (event_id, user_id, contribution, updated_at)
    values (p_event_id, p_user_id, p_amount, now())
  on conflict (event_id, user_id) do update
    set contribution = public.tour_coop_contributions.contribution + p_amount, updated_at = now();
  return jsonb_build_object('progress', v_progress, 'target', v_target,
                            'complete', v_progress >= v_target);
end;
$$;

-- =============================================================================
-- RLS — new tables (service-role bypasses; policies backstop public/direct keys)
-- =============================================================================
alter table public.tour_board_templates     enable row level security;
alter table public.tour_energy               enable row level security;
alter table public.tour_board_state          enable row level security;
alter table public.tour_reward_ledger        enable row level security;
alter table public.tour_chests               enable row level security;
alter table public.tour_challenges           enable row level security;
alter table public.tour_challenge_attempts   enable row level security;
alter table public.tour_coop_events          enable row level security;
alter table public.tour_coop_contributions   enable row level security;

-- Board templates + co-op events: public read (clients render them), writes service-role.
drop policy if exists tour_board_templates_public_read on public.tour_board_templates;
create policy tour_board_templates_public_read on public.tour_board_templates
  for select to anon, authenticated using (active);

drop policy if exists tour_coop_events_public_read on public.tour_coop_events;
create policy tour_coop_events_public_read on public.tour_coop_events
  for select to anon, authenticated using (true);

-- Challenges: public read (friends see them to race), writes service-role.
drop policy if exists tour_challenges_public_read on public.tour_challenges;
create policy tour_challenges_public_read on public.tour_challenges
  for select to anon, authenticated using (true);

-- Owner-read of a player's own private state; writes service-role only.
drop policy if exists tour_energy_owner_read on public.tour_energy;
create policy tour_energy_owner_read on public.tour_energy
  for select to authenticated using (user_id = auth.uid());

drop policy if exists tour_board_state_owner_read on public.tour_board_state;
create policy tour_board_state_owner_read on public.tour_board_state
  for select to authenticated using (user_id = auth.uid());

drop policy if exists tour_chests_owner_read on public.tour_chests;
create policy tour_chests_owner_read on public.tour_chests
  for select to authenticated using (user_id = auth.uid());

drop policy if exists tour_challenge_attempts_owner_read on public.tour_challenge_attempts;
create policy tour_challenge_attempts_owner_read on public.tour_challenge_attempts
  for select to authenticated using (user_id = auth.uid());

drop policy if exists tour_coop_contributions_owner_read on public.tour_coop_contributions;
create policy tour_coop_contributions_owner_read on public.tour_coop_contributions
  for select to authenticated using (user_id = auth.uid());

-- tour_reward_ledger: NO anon/authenticated policy → service-role only.

-- =============================================================================
-- EXECUTE grants: service-role only (SECURITY DEFINER; never anon/authenticated)
-- =============================================================================
do $$
declare
  fn text;
  sigs text[] := array[
    'public.tour_energy_accrue(uuid)',
    'public.tour_energy_snapshot(uuid)',
    'public.tour_sync(uuid)',
    'public.tour_spend_energy_and_move(uuid, integer, integer, text, jsonb)',
    'public.tour_resolve_gig(uuid, text, uuid, integer, integer, integer, text, text, jsonb)',
    'public.tour_open_chest(uuid, uuid, integer, integer, jsonb)',
    'public.tour_claim_milestone(uuid, integer, integer, text, text, text, jsonb)',
    'public.tour_travel_city(uuid, text, bigint, text)',
    'public.tour_clear_headliner(uuid)',
    'public.tour_post_challenge(uuid, uuid, text, text, bigint, text, uuid, timestamptz)',
    'public.tour_record_attempt(uuid, uuid, bigint, text, uuid)',
    'public.tour_contribute_coop(text, uuid, bigint)'
  ];
begin
  foreach fn in array sigs loop
    execute format('revoke all on function %s from public', fn);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', fn);
    end if;
  end loop;
end;
$$;

-- =============================================================================
-- Seed: the first city (Synthwave City). Idempotent.
-- =============================================================================
insert into public.tour_board_templates (id, name, tier, min_level, theme, tiles, milestone_target, reward_table)
values (
  'synthwave_city', 'Synthwave City', 1, 1,
  jsonb_build_object(
    'palette', jsonb_build_object('primary', '#7c3aed', 'secondary', '#06b6d4', 'accent', '#ec4899', 'bg', '#0b0121'),
    'music_bed', 'bed_synthwave_city', 'vfx', 'neon_grid'
  ),
  jsonb_build_array(
    jsonb_build_object('type','start'),
    jsonb_build_object('type','venue','weight',3), jsonb_build_object('type','rep','amount',5),
    jsonb_build_object('type','venue','weight',3), jsonb_build_object('type','chest','tier','common'),
    jsonb_build_object('type','venue','weight',4), jsonb_build_object('type','event','effect','rep_x2'),
    jsonb_build_object('type','venue','weight',4), jsonb_build_object('type','rep','amount',10),
    jsonb_build_object('type','fork'),
    jsonb_build_object('type','venue','weight',5), jsonb_build_object('type','chest','tier','rare'),
    jsonb_build_object('type','venue','weight',5), jsonb_build_object('type','headliner','difficulty','hard')
  ),
  100,
  jsonb_build_object(
    'milestones', jsonb_build_array(
      jsonb_build_object('index',1,'rep',30,'tier','common'),
      jsonb_build_object('index',2,'rep',70,'tier','rare'),
      jsonb_build_object('index',3,'rep',100,'tier','epic')
    ),
    'chest_odds', jsonb_build_object(
      'common', jsonb_build_object('encores', jsonb_build_array(1,2,3), 'unlock_token_pct', 10),
      'rare',   jsonb_build_object('encores', jsonb_build_array(3,4,5), 'unlock_token_pct', 30),
      'epic',   jsonb_build_object('encores', jsonb_build_array(5,8,10), 'unlock_token_pct', 60)
    )
  )
)
on conflict (id) do nothing;
