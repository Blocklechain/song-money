#!/usr/bin/env bash
# =============================================================================
# scripts/verify-db.sh — run the DB-level invariant checks (SPEC §19/§23)
# =============================================================================
# Executes supabase/migrations/0004_verify.sql with the opt-in GUC set, so it
# runs its assertions (case-insensitive username uniqueness, non-negative
# balance guard, token idempotency, ledger append-only, duplicate-purchase
# prevention, durable unlock uniqueness). Prints "ALL CHECKS PASSED" on success
# and exits non-zero on any failure.
#
#   scripts/verify-db.sh                 # against $DATABASE_URL
#   scripts/verify-db.sh "$TEST_DATABASE_URL"
# =============================================================================
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_lib.sh"

load_env
need psql

TARGET_URL="${1:-$DATABASE_URL}"
VERIFY_SQL="$MIGRATIONS_DIR/0004_verify.sql"
[ -f "$VERIFY_SQL" ] || die "verify migration missing: $VERIFY_SQL"

log "running DB invariant checks against $(db_name_from_url "$TARGET_URL")"
# ON_ERROR_STOP so a RAISE inside the DO block fails the script.
psql "$TARGET_URL" -v ON_ERROR_STOP=1 \
  -c "set songmoney.run_tests = 'on';" \
  -f "$VERIFY_SQL"
ok "DB invariant checks passed"
