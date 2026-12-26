-- =============================================================================
-- song.money Rhythm — 0006_economy_rpcs.sql
-- Phase-3 money-path atomicity (SPEC §10).
--
-- Two value-moving sequences were previously issued as separate statements from
-- the API (services/api/src/modules/*), so a failure (or 500) between them could
-- leave split state:
--   * publishSong        — consumed an upload token, then flipped the song to
--                          `published` as two statements. SPEC §10 requires the
--                          token be consumed ONLY on reaching `published`; a crash
--                          between them inverted that (token gone, song unpublished).
--   * reversePurchase()  — set purchase_transactions.status, then inserted the
--                          negative refund/revocation ledger row as two statements;
--                          a crash between them split the reversal.
--
-- These `SECURITY DEFINER` RPCs make each sequence a single transaction (all or
-- nothing). They run as the migration owner and are invoked by the service-role
-- API; EXECUTE is restricted to service_role (revoked from anon/authenticated).
--
-- Idempotency (never double-spend):
--   * publish_song keys the single upload debit on `publish_consume:<song_id>` —
--     byte-IDENTICAL to the API publish path (entitlements/publish.ts
--     ::publishIdempotencyKey) AND the chart-worker publish step
--     (services/chart-worker/.../steps.py). Whichever publish path runs first
--     consumes exactly one token; the other is a no-op via
--     UNIQUE(idempotency_key). The status flip is unconditional + idempotent.
--   * reverse_purchase keys the negative ledger row on `<reason>:<transaction_id>`,
--     matching iap/store.ts, so a replayed reversal never double-reverses.
--
-- Every statement is IDEMPOTENT (CREATE OR REPLACE + guarded grants), consistent
-- with 0001/0002. Balance math still flows through token_tx_apply() + the
-- token_accounts CHECK (>= 0): these RPCs only INSERT ledger rows, never compute
-- balances in SQL.
-- =============================================================================

-- --- publish_song: debit one upload token + flip to published, atomically ----
-- Returns jsonb { token_consumed: bool, published_at: timestamptz }.
-- Ownership + publishable-status gating stay in the API (entitlements/service.ts
-- asserts them before calling); the ownership filter here is a defensive backstop
-- and, if it matches no row, the whole transaction (including any debit) aborts —
-- so a token is never consumed without the song actually publishing.
create or replace function public.publish_song(p_song_id uuid, p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_key          text := 'publish_consume:' || p_song_id::text;
  v_free         integer;
  v_purchased    integer;
  v_source       text;
  v_already      boolean;
  v_consumed     boolean := false;
  v_published_at timestamptz;
begin
  -- Serialize concurrent publishes for this user's upload bucket (same lock the
  -- worker's publish transaction takes), so the idempotency check + debit are
  -- race-free.
  perform 1 from public.token_accounts
    where user_id = p_user_id and kind = 'upload'
    for update;

  select exists (
    select 1 from public.token_transactions where idempotency_key = v_key
  ) into v_already;

  if not v_already then
    select free_balance, purchased_balance
      into v_free, v_purchased
      from public.token_accounts
      where user_id = p_user_id and kind = 'upload';
    v_free := coalesce(v_free, 0);
    v_purchased := coalesce(v_purchased, 0);

    if v_free > 0 then
      v_source := 'free';
    elsif v_purchased > 0 then
      v_source := 'purchased';
    else
      -- Insufficient tokens: abort the whole transaction (nothing published).
      raise exception 'insufficient upload tokens for user %', p_user_id
        using errcode = 'check_violation';
    end if;

    -- The BEFORE trigger derives balance_after and the CHECK (>= 0) aborts an
    -- overdraw, rolling back the status flip below with it.
    insert into public.token_transactions
      (user_id, kind, source, reason, delta, balance_after, idempotency_key, reference_id)
    values
      (p_user_id, 'upload', v_source, 'publish_consume', -1, 0, v_key, p_song_id);
    v_consumed := true;
  end if;

  update public.songs
    set status = 'published',
        published_at = coalesce(published_at, now())
    where id = p_song_id
      and artist_id in (select id from public.artist_profiles where user_id = p_user_id)
    returning published_at into v_published_at;

  if not found then
    -- No owned song flipped: abort (rolls back the debit) rather than leave the
    -- token consumed without a published song.
    raise exception 'song % not publishable for user %', p_song_id, p_user_id
      using errcode = 'no_data_found';
  end if;

  return jsonb_build_object(
    'token_consumed', v_consumed,
    'published_at', v_published_at
  );
end;
$$;

-- --- reverse_purchase: status update + reversal grant/ledger, atomically ------
-- Returns jsonb { status, transaction_id }. p_status is the verifier-decided
-- outcome ('refunded' | 'revoked'); the reversal it drives (deactivate the
-- entitlement OR insert the negative token ledger row) runs in the same
-- transaction as the status update, so a mid-way failure can never split them.
create or replace function public.reverse_purchase(p_transaction_id text, p_status text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_purchase_user uuid;
  v_product_id    text;
  v_kind          text;
  v_entitlement   text;
  v_token_amount  integer;
  v_reason        text;
  v_key           text;
begin
  if p_status not in ('refunded', 'revoked') then
    raise exception 'invalid reversal status %', p_status
      using errcode = 'invalid_parameter_value';
  end if;

  select user_id, product_id
    into v_purchase_user, v_product_id
    from public.purchase_transactions
    where transaction_id = p_transaction_id
    for update;
  if not found then
    raise exception 'purchase % not found', p_transaction_id
      using errcode = 'no_data_found';
  end if;

  update public.purchase_transactions
    set status = p_status
    where transaction_id = p_transaction_id;

  select kind, entitlement, token_amount
    into v_kind, v_entitlement, v_token_amount
    from public.token_products
    where apple_product_id = v_product_id;

  if v_entitlement is not null then
    update public.purchase_entitlements
      set active = false
      where user_id = v_purchase_user and entitlement = v_entitlement;
  elsif v_kind is not null and v_token_amount is not null then
    v_reason := case when p_status = 'refunded' then 'refund' else 'revocation' end;
    v_key := v_reason || ':' || p_transaction_id;
    begin
      insert into public.token_transactions
        (user_id, kind, source, reason, delta, balance_after, idempotency_key, reference_id)
      values
        (v_purchase_user, v_kind, 'purchased', v_reason, -v_token_amount, 0, v_key, null);
    exception when unique_violation then
      null;  -- already reversed for this transaction — idempotent no-op.
    end;
  end if;

  return jsonb_build_object('status', p_status, 'transaction_id', p_transaction_id);
end;
$$;

-- --- EXECUTE grants: service-role only (SECURITY DEFINER; never anon/auth) ----
do $$
begin
  revoke all on function public.publish_song(uuid, uuid) from public;
  revoke all on function public.reverse_purchase(text, text) from public;
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.publish_song(uuid, uuid) to service_role;
    grant execute on function public.reverse_purchase(text, text) to service_role;
  end if;
end;
$$;
