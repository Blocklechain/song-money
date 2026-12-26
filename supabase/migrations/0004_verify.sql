-- =============================================================================
-- song.money Rhythm — 0004_verify.sql
-- SQL-level verification of the DB-LEVEL invariants SPEC §19/§23 require. This
-- file is GUC-GATED: it is a NO-OP during normal migrate / `supabase db reset`
-- and runs its assertions only when the session opts in:
--
--     psql "$DATABASE_URL" \
--       -c "set songmoney.run_tests = 'on';" \
--       -f supabase/migrations/0004_verify.sql
--
-- On success it prints "ALL CHECKS PASSED" and exits 0 (test data is created
-- under a throwaway account and then purged). On any failure it RAISES, which
-- aborts with a non-zero exit so CI catches it.
--
-- Requires the Supabase `auth` schema (auth.users). Run against Supabase local
-- (`supabase db reset`) or the documented dev shim (supabase/migrations lives in
-- the DB agent's scope; the shim used for CI is described in the delivery note).
--
-- Covers (SPEC §23): case-insensitive username uniqueness; non-negative balance
-- guard; token idempotency (exactly-once); ledger append-only immutability;
-- duplicate-purchase prevention; durable unlock uniqueness.
-- =============================================================================

do $$
declare
  u1 uuid := '00000000-0000-4000-8000-000000000001';
  u2 uuid := '00000000-0000-4000-8000-000000000002';
  s1 uuid := '00000000-0000-4000-8000-0000000000a1';
  artist1 uuid;
  bucket integer;
  ok boolean;
begin
  if coalesce(current_setting('songmoney.run_tests', true), 'off') <> 'on' then
    raise notice '0004_verify: skipped (set songmoney.run_tests=''on'' to run the checks)';
    return;
  end if;

  -- Allow the final cleanup to cascade through the append-only ledger.
  perform set_config('songmoney.allow_purge', 'on', true);

  -- Clean any residue from a previous aborted run.
  delete from auth.users where id in (u1, u2);

  -- --- Fixtures -------------------------------------------------------------
  insert into auth.users (id, email) values
    (u1, 'verify1@example.test'),
    (u2, 'verify2@example.test');
  insert into public.profiles (id, username, username_display) values
    (u1, 'Alice', 'Alice');
  insert into public.artist_profiles (user_id, display_name) values (u1, 'Alice') returning id into artist1;
  insert into public.songs (id, artist_id, title, status) values (s1, artist1, 'Verify Song', 'published');

  -- =========================================================================
  -- CHECK 1 — case-insensitive username uniqueness (citext). Inserting a case
  -- variant of an existing username must be rejected at the DB level.
  -- =========================================================================
  ok := false;
  begin
    insert into public.profiles (id, username, username_display) values (u2, 'alice', 'alice');
  exception when unique_violation then
    ok := true;
  end;
  if not ok then
    raise exception 'CHECK 1 FAILED: case-insensitive duplicate username ("alice" vs "Alice") was accepted';
  end if;
  raise notice 'CHECK 1 PASS: citext username uniqueness rejects case variants';

  -- Create the second account (distinct username) for the economy checks.
  insert into public.profiles (id, username, username_display) values (u2, 'bob', 'bob');

  -- =========================================================================
  -- CHECK 2 — non-negative balance guard. Grant 5 free unlock tokens, then try
  -- to consume 10. The token_accounts CHECK(>=0) must abort the consume.
  -- =========================================================================
  insert into public.token_transactions
    (user_id, kind, source, reason, delta, balance_after, idempotency_key)
  values (u2, 'unlock', 'free', 'signup_grant', 5, 0, 'verify:grant:'||u2);

  select free_balance into bucket from public.token_accounts where user_id = u2 and kind = 'unlock';
  if bucket <> 5 then
    raise exception 'CHECK 2a FAILED: derived free balance is % (expected 5)', bucket;
  end if;

  ok := false;
  begin
    insert into public.token_transactions
      (user_id, kind, source, reason, delta, balance_after, idempotency_key)
    values (u2, 'unlock', 'free', 'unlock_consume', -10, 0, 'verify:overspend:'||u2);
  exception when check_violation then
    ok := true;
  end;
  if not ok then
    raise exception 'CHECK 2 FAILED: consuming 10 from a balance of 5 was allowed (negative balance)';
  end if;
  -- Balance must be unchanged (the whole insert rolled back).
  select free_balance into bucket from public.token_accounts where user_id = u2 and kind = 'unlock';
  if bucket <> 5 then
    raise exception 'CHECK 2 FAILED: balance changed to % after a rejected overspend (expected 5)', bucket;
  end if;
  raise notice 'CHECK 2 PASS: non-negative balance guard held and balance_after is derived';

  -- =========================================================================
  -- CHECK 3 — token idempotency (exactly-once). Re-applying the same
  -- idempotency_key must conflict (so a retried grant/spend never double-counts).
  -- =========================================================================
  ok := false;
  begin
    insert into public.token_transactions
      (user_id, kind, source, reason, delta, balance_after, idempotency_key)
    values (u2, 'unlock', 'free', 'signup_grant', 5, 0, 'verify:grant:'||u2);
  exception when unique_violation then
    ok := true;
  end;
  if not ok then
    raise exception 'CHECK 3 FAILED: duplicate idempotency_key was accepted';
  end if;
  raise notice 'CHECK 3 PASS: token_transactions idempotency_key is exactly-once';

  -- =========================================================================
  -- CHECK 4 — ledger append-only immutability. UPDATE/DELETE must be blocked.
  -- =========================================================================
  ok := false;
  begin
    update public.token_transactions set delta = 0 where user_id = u2;
  exception when others then
    ok := true;  -- restrict_violation from prevent_mutation()
  end;
  if not ok then
    raise exception 'CHECK 4 FAILED: a token_transactions row was mutable (UPDATE allowed)';
  end if;
  raise notice 'CHECK 4 PASS: token ledger is append-only (UPDATE blocked)';

  -- =========================================================================
  -- CHECK 5 — duplicate-purchase prevention: UNIQUE(transaction_id).
  -- =========================================================================
  insert into public.purchase_transactions (user_id, product_id, transaction_id, status)
  values (u2, 'unlock_token_10', 'apple-txn-verify-1', 'verified');
  ok := false;
  begin
    insert into public.purchase_transactions (user_id, product_id, transaction_id, status)
    values (u2, 'unlock_token_10', 'apple-txn-verify-1', 'verified');
  exception when unique_violation then
    ok := true;
  end;
  if not ok then
    raise exception 'CHECK 5 FAILED: duplicate Apple transaction_id was accepted';
  end if;
  raise notice 'CHECK 5 PASS: duplicate-purchase prevention (UNIQUE transaction_id) held';

  -- =========================================================================
  -- CHECK 6 — durable unlock uniqueness: UNIQUE(user_id, song_id).
  -- =========================================================================
  insert into public.player_song_unlocks (user_id, song_id, source) values (u2, s1, 'token');
  ok := false;
  begin
    insert into public.player_song_unlocks (user_id, song_id, source) values (u2, s1, 'token');
  exception when unique_violation then
    ok := true;
  end;
  if not ok then
    raise exception 'CHECK 6 FAILED: a song was unlocked twice for the same player';
  end if;
  raise notice 'CHECK 6 PASS: permanent unlock is unique per (player, song)';

  -- --- Cleanup (purge escape hatch is enabled) ------------------------------
  delete from auth.users where id in (u1, u2);

  raise notice '0004_verify: ALL CHECKS PASSED';
end;
$$;
