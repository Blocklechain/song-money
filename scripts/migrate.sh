#!/usr/bin/env bash
# =============================================================================
# scripts/migrate.sh — (re)apply the dev auth shim + migrations (idempotent)
# =============================================================================
# Applies infrastructure/supabase/00_dev_auth_shim.sql then
# supabase/migrations/0001..0003 to a target database. Defaults to the dev
# database ($DATABASE_URL); pass a URL to target another (e.g. the test DB).
#
#   scripts/migrate.sh
#   scripts/migrate.sh "$TEST_DATABASE_URL"
# =============================================================================
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_lib.sh"

load_env
need psql

TARGET_URL="${1:-$DATABASE_URL}"
ensure_database "$TARGET_URL"
wait_for_pg "$TARGET_URL" 30 || die "cannot connect to $TARGET_URL"
apply_schema "$TARGET_URL"
ok "migrations applied to $(db_name_from_url "$TARGET_URL")"
