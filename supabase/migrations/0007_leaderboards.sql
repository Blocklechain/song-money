-- =============================================================================
-- song.money Rhythm — 0007_leaderboards.sql
-- Phase-4 competitive-integrity atomicity + durability (SPEC §16, §21).
--
-- Three cross-cutting rootLevelNeeds from docs/LEADERBOARDS.md §8 that need a
-- migration (owned by the DB agent), each mirroring the 0006 economy-RPC style:
-- SECURITY DEFINER functions invoked by the service-role API, EXECUTE revoked
-- from public and granted to service_role only, every statement idempotent
-- (CREATE OR REPLACE / IF NOT EXISTS / guarded constraint + grants), RLS-aware
-- (the functions run as owner and bypass RLS; new state tables enable RLS with
-- NO anon/authenticated policy, so only the definer/service-role can touch them).
--
--   1. submit_score            — the atomic ranked-write RPC the scores store
--                                (scores/store.ts::commitSubmission) calls. ONE
--                                transaction: insert score_submissions (UNIQUE
--                                session_id is the dedupe backstop), flip the
--                                gameplay_sessions row to 'submitted', upsert the
--                                best leaderboard_entries row for (chart,user)
--                                from an ACCEPTED result only, and return the
--                                stored row + the 1-based chart rank + whether it
--                                beat the player's prior best (rootLevelNeed #1).
--   2. moderate_leaderboard_submission + the moderation_actions enum values —
--                                a durable audit row for leaderboard flag/restore,
--                                AND a next-best fallback: a flagged best drops to
--                                the user's next legitimate score rather than
--                                vanishing them from the board (rootLevelNeed #2).
--   3. rate_limit_consume + rate_limit_counters — a shared, durable Postgres
--                                fixed-window limiter so the session-open 429 gate
--                                and the submission rate_limited flag hold caps
--                                ACROSS instances and restarts, not per-process
--                                (rootLevelNeed #3, SPEC §16 anti-abuse).
--
-- Balance/scoring math is NOT done in SQL: the authoritative score is recomputed
-- server-side (scores/recompute.ts) and passed in; these RPCs only persist it
-- atomically and derive the rank/personal-best from the stored rows.
-- =============================================================================

-- =============================================================================
-- 1. submit_score — the atomic ranked competitive write (rootLevelNeed #1)
-- =============================================================================
-- Contract (scores/store.ts::commitSubmission wires these exact named args):
--   submit_score(p_session_id, p_user_id, p_song_id, p_chart_id, p_difficulty,
--     p_score, p_accuracy, p_max_combo, p_grade, p_full_combo, p_perfect_play,
--     p_judgment_counts, p_flagged)
--   -> jsonb { submission_id uuid, created_at timestamptz, rank int|null,
--              personal_best bool }
--
-- A flagged (suspicious / mismatched / rate-limited) result is recorded but
-- NEVER improves a ranking row and returns rank=null (docs/LEADERBOARDS.md §6).
create or replace function public.submit_score(
  p_session_id uuid,
  p_user_id uuid,
  p_song_id uuid,
  p_chart_id uuid,
  p_difficulty text,
  p_score bigint,
  p_accuracy numeric,
  p_max_combo integer,
  p_grade text,
  p_full_combo boolean,
  p_perfect_play boolean,
  p_judgment_counts jsonb,
  p_flagged boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_submission_id uuid;
  v_created_at    timestamptz;
  v_prev_best     bigint;
  v_user_best     bigint;
  v_personal_best boolean := false;
  v_rank          integer := null;
begin
  -- Serialize concurrent commits for this (chart,user) best row so the
  -- read-modify-write of leaderboard_entries + the rank read are race-free
  -- (same lock discipline as the 0006 economy spends).
  perform 1 from public.leaderboard_entries
    where chart_id = p_chart_id and user_id = p_user_id
    for update;

  -- (a) Insert the submission. UNIQUE(session_id) is the idempotency/dedupe
  -- backstop: a duplicate raises unique_violation and aborts the WHOLE tx (no
  -- half-recorded best), which the service surfaces as a conflict.
  insert into public.score_submissions
    (session_id, user_id, song_id, chart_id, score, accuracy, max_combo, grade,
     full_combo, perfect_play, judgment_counts, flagged)
  values
    (p_session_id, p_user_id, p_song_id, p_chart_id, p_score, p_accuracy,
     p_max_combo, p_grade, p_full_combo, p_perfect_play, p_judgment_counts, p_flagged)
  returning id, created_at into v_submission_id, v_created_at;

  -- (b) Flip the session to submitted (one allowed submission).
  update public.gameplay_sessions
    set status = 'submitted'
    where id = p_session_id;

  -- (c) Only an ACCEPTED (non-flagged) submission can improve the ranked best.
  if not p_flagged then
    select best_score into v_prev_best
      from public.leaderboard_entries
      where chart_id = p_chart_id and user_id = p_user_id;

    if v_prev_best is null then
      insert into public.leaderboard_entries
        (chart_id, song_id, difficulty, user_id, best_score, best_submission_id)
      values
        (p_chart_id, p_song_id, p_difficulty, p_user_id, p_score, v_submission_id);
      v_personal_best := true;
    elsif p_score > v_prev_best then
      update public.leaderboard_entries
        set best_score = p_score,
            best_submission_id = v_submission_id,
            updated_at = now()
        where chart_id = p_chart_id and user_id = p_user_id;
      v_personal_best := true;
    end if;

    -- The player's current best on this chart after the upsert.
    v_user_best := greatest(p_score, coalesce(v_prev_best, p_score));

    -- 1-based competition rank among VISIBLE entries for this chart: best
    -- submission NOT flagged AND the song published — the SAME visibility rule
    -- the read path enforces (leaderboards/visibility.ts). Count of entries
    -- strictly ahead + 1 (ties share a rank).
    select count(*) + 1 into v_rank
      from public.leaderboard_entries e
      join public.score_submissions bs on bs.id = e.best_submission_id
      join public.songs sg on sg.id = e.song_id
      where e.chart_id = p_chart_id
        and bs.flagged = false
        and sg.status = 'published'
        and e.best_score > v_user_best;
  end if;

  return jsonb_build_object(
    'submission_id', v_submission_id,
    'created_at', v_created_at,
    'rank', v_rank,
    'personal_best', v_personal_best
  );
end;
$$;

-- =============================================================================
-- 2. Leaderboard-moderation audit + next-best fallback (rootLevelNeed #2)
-- =============================================================================
-- Extend the moderation_actions.action CHECK with the leaderboard values so a
-- flag/remove/restore writes a durable audit row (the table is append-only).
alter table public.moderation_actions drop constraint if exists moderation_actions_action_check;
alter table public.moderation_actions add constraint moderation_actions_action_check
  check (action in (
    'remove_song','unpublish','suspend_artist','block_user',
    'approve_featured','restore','dismiss_report',
    'hide_leaderboard_entry','restore_leaderboard_entry'
  ));

-- moderate_leaderboard_submission: flip a submission's `flagged`, RECOMPUTE the
-- (chart,user) leaderboard entry from the user's best NON-FLAGGED submission
-- (so a hidden best falls back to the next legitimate score, and a restore
-- re-adds the entry — never a coarse all-or-nothing drop), and write a durable
-- moderation_actions audit row — all in one transaction. Returns { exists }.
create or replace function public.moderate_leaderboard_submission(
  p_submission_id uuid,
  p_flagged boolean,
  p_actor_id uuid,
  p_action text,
  p_notes text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id    uuid;
  v_chart_id   uuid;
  v_song_id    uuid;
  v_difficulty text;
  v_best_sub   uuid;
  v_best_score bigint;
begin
  update public.score_submissions
    set flagged = p_flagged
    where id = p_submission_id
    returning user_id, chart_id, song_id
    into v_user_id, v_chart_id, v_song_id;
  if not found then
    return jsonb_build_object('exists', false);
  end if;

  -- score_submissions carries no difficulty; resolve it from the bound chart so
  -- the re-pointed leaderboard_entries row keeps its (song,difficulty) scope.
  select difficulty into v_difficulty from public.song_charts where id = v_chart_id;

  -- Re-point the (chart,user) best to the highest NON-FLAGGED submission; if the
  -- user has none left, drop the entry. This is the next-best fallback (a flagged
  -- best no longer vanishes the whole player from the board) and also the restore
  -- path (lifting a flag re-adds the now-eligible entry).
  select id, score into v_best_sub, v_best_score
    from public.score_submissions
    where chart_id = v_chart_id and user_id = v_user_id and flagged = false
    order by score desc, created_at asc
    limit 1;

  if v_best_sub is null then
    delete from public.leaderboard_entries
      where chart_id = v_chart_id and user_id = v_user_id;
  else
    insert into public.leaderboard_entries
      (chart_id, song_id, difficulty, user_id, best_score, best_submission_id)
    values
      (v_chart_id, v_song_id, v_difficulty, v_user_id, v_best_score, v_best_sub)
    on conflict (chart_id, user_id)
      do update set best_score = excluded.best_score,
                    best_submission_id = excluded.best_submission_id,
                    updated_at = now();
  end if;

  -- Durable audit (SPEC §16). moderation_actions is append-only; INSERT only.
  insert into public.moderation_actions (actor_id, action, target_type, target_id, notes)
  values (p_actor_id, p_action, 'score_submission', p_submission_id, p_notes);

  return jsonb_build_object('exists', true);
end;
$$;

-- =============================================================================
-- 3. Shared, durable fixed-window rate limiter (rootLevelNeed #3)
-- =============================================================================
-- One row per bucket key; a fixed window resets the first time an attempt lands
-- at/after its window end. Service-only (RLS on, no anon/auth policy): only the
-- SECURITY DEFINER function below (and the service role) ever touch it.
create table if not exists public.rate_limit_counters (
  bucket_key      text primary key,
  window_start_ms bigint not null,
  count           integer not null default 0,
  updated_at      timestamptz not null default now()
);
alter table public.rate_limit_counters enable row level security;

-- rate_limit_consume: record one attempt for `p_key` under (p_limit, p_window_ms)
-- and decide if it is permitted — the DURABLE, cross-instance equivalent of the
-- in-process fixed window in sessions/rate-limit.ts. Returns jsonb
-- { allowed bool, limit int, remaining int, retry_after_ms bigint }.
create or replace function public.rate_limit_consume(
  p_key text,
  p_limit integer,
  p_window_ms bigint
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now_ms bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  v_start  bigint;
  v_count  integer;
begin
  -- A non-positive limit or window is disabled (always allowed) — matches the
  -- in-memory limiter's explicit opt-out.
  if p_limit <= 0 or p_window_ms <= 0 then
    return jsonb_build_object('allowed', true, 'limit', p_limit, 'remaining', p_limit, 'retry_after_ms', 0);
  end if;

  -- Ensure the bucket row exists, then lock it for the read-modify-write.
  insert into public.rate_limit_counters (bucket_key, window_start_ms, count)
    values (p_key, v_now_ms, 0)
  on conflict (bucket_key) do nothing;

  select window_start_ms, count into v_start, v_count
    from public.rate_limit_counters
    where bucket_key = p_key
    for update;

  -- Fresh window (new or elapsed): start a new bucket at this attempt.
  if v_start is null or (v_now_ms - v_start) >= p_window_ms then
    update public.rate_limit_counters
      set window_start_ms = v_now_ms, count = 1, updated_at = now()
      where bucket_key = p_key;
    return jsonb_build_object('allowed', true, 'limit', p_limit, 'remaining', p_limit - 1, 'retry_after_ms', 0);
  end if;

  -- Window active + at the ceiling: reject with time-to-reset.
  if v_count >= p_limit then
    return jsonb_build_object(
      'allowed', false, 'limit', p_limit, 'remaining', 0,
      'retry_after_ms', v_start + p_window_ms - v_now_ms
    );
  end if;

  -- Window active + budget left: consume one.
  update public.rate_limit_counters
    set count = v_count + 1, updated_at = now()
    where bucket_key = p_key;
  return jsonb_build_object(
    'allowed', true, 'limit', p_limit, 'remaining', p_limit - (v_count + 1), 'retry_after_ms', 0
  );
end;
$$;

-- =============================================================================
-- EXECUTE grants: service-role only (SECURITY DEFINER; never anon/authenticated)
-- =============================================================================
do $$
begin
  revoke all on function public.submit_score(uuid, uuid, uuid, uuid, text, bigint, numeric, integer, text, boolean, boolean, jsonb, boolean) from public;
  revoke all on function public.moderate_leaderboard_submission(uuid, boolean, uuid, text, text) from public;
  revoke all on function public.rate_limit_consume(text, integer, bigint) from public;
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.submit_score(uuid, uuid, uuid, uuid, text, bigint, numeric, integer, text, boolean, boolean, jsonb, boolean) to service_role;
    grant execute on function public.moderate_leaderboard_submission(uuid, boolean, uuid, text, text) to service_role;
    grant execute on function public.rate_limit_consume(text, integer, bigint) to service_role;
  end if;
end;
$$;
