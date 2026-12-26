#!/usr/bin/env bash
# =============================================================================
# scripts/seed.sh — seed a DEV artist + player account (idempotent) (devx)
# =============================================================================
# Reference/catalog seed (free-grant defs, IAP products, achievements) is part
# of the migrations (0003_seed.sql). This adds DEVELOPMENT user data: one artist
# account (with an artist profile + signup token grants) and one player account,
# using fixed UUIDs so it is safe to re-run and easy to reference from the E2E
# test and manual API calls.
#
# In production these accounts are created by Supabase Auth + the API's signup
# flow. Here we insert them directly (through the dev auth shim) because no Auth
# gateway runs locally — a clearly-scoped dev seed, printed on every run.
#
#   scripts/seed.sh            # seeds into $DATABASE_URL
# =============================================================================
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_lib.sh"

load_env
need psql

ARTIST_USER_ID="11111111-1111-4111-8111-111111111111"
ARTIST_ID="1a1a1a1a-1111-4111-8111-111111111111"
PLAYER_USER_ID="22222222-2222-4222-8222-222222222222"

log "seeding DEV artist + player into $(db_name_from_url "$DATABASE_URL")"

psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q \
  -v artist_user="$ARTIST_USER_ID" \
  -v artist_id="$ARTIST_ID" \
  -v player_user="$PLAYER_USER_ID" <<'SQL'
begin;

-- Auth users (dev shim stand-in for Supabase Auth).
insert into auth.users (id, email) values
  (:'artist_user', 'dev-artist@songmoney.local'),
  (:'player_user', 'dev-player@songmoney.local')
on conflict (id) do nothing;

-- Profiles (case-insensitive unique username).
insert into public.profiles (id, username, username_display, is_artist) values
  (:'artist_user', 'dev_artist', 'dev_artist', true),
  (:'player_user', 'dev_player', 'dev_player', false)
on conflict (id) do nothing;

-- Artist profile (fixed id so the E2E can attach songs to it).
insert into public.artist_profiles (id, user_id, display_name, bio) values
  (:'artist_id', :'artist_user', 'Dev Artist', 'Local development artist account.')
on conflict (user_id) do nothing;

-- Signup token grants, exactly-once via deterministic idempotency_key.
-- Artist gets the upload grant; player gets the unlock grant (SPEC §10).
--
-- NB: we guard with WHERE NOT EXISTS rather than `ON CONFLICT DO NOTHING`,
-- because token_transactions has a BEFORE INSERT trigger (token_tx_apply) that
-- credits token_accounts. With ON CONFLICT the trigger fires BEFORE the
-- conflict is detected, so a re-run would credit the balance again even though
-- the duplicate ledger row is skipped — the grant would double. WHERE NOT
-- EXISTS makes the INSERT ... SELECT yield zero rows on re-run, so the trigger
-- never fires. (This same hazard affects the API's signup-grant path — see the
-- delivery note / rootLevelNeeds.)
insert into public.token_transactions
  (user_id, kind, source, reason, delta, balance_after, idempotency_key)
select :'artist_user', g.kind, 'free', 'signup_grant', g.amount, 0,
       'signup_grant:' || g.kind || ':' || :'artist_user'
from public.free_grant_definitions g
where g.active and g.kind = 'upload'
  and not exists (
    select 1 from public.token_transactions t
    where t.idempotency_key = 'signup_grant:' || g.kind || ':' || :'artist_user'
  );

insert into public.token_transactions
  (user_id, kind, source, reason, delta, balance_after, idempotency_key)
select :'player_user', g.kind, 'free', 'signup_grant', g.amount, 0,
       'signup_grant:' || g.kind || ':' || :'player_user'
from public.free_grant_definitions g
where g.active and g.kind = 'unlock'
  and not exists (
    select 1 from public.token_transactions t
    where t.idempotency_key = 'signup_grant:' || g.kind || ':' || :'player_user'
  );

commit;
SQL

ok "seeded dev accounts:"
cat >&2 <<EOF
  artist  user_id=$ARTIST_USER_ID  artist_id=$ARTIST_ID  (username dev_artist, +10 upload tokens)
  player  user_id=$PLAYER_USER_ID  (username dev_player, +100 unlock tokens)
EOF
