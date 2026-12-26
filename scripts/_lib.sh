#!/usr/bin/env bash
# =============================================================================
# scripts/_lib.sh — shared helpers for the song.money Rhythm dev scripts (devx)
# =============================================================================
# Sourced by the other scripts. Provides: repo-root resolution, env loading,
# logging, tool checks, and Postgres readiness/DB helpers. Everything is
# idempotent and safe to re-run.
# =============================================================================

set -euo pipefail

# --- paths -------------------------------------------------------------------
# Resolve the repo root from this file's location (scripts/ is one level down).
_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$_LIB_DIR/.." && pwd)"
INFRA_DIR="$REPO_ROOT/infrastructure"
MIGRATIONS_DIR="$REPO_ROOT/supabase/migrations"
DEV_AUTH_SHIM="$INFRA_DIR/supabase/00_dev_auth_shim.sql"

# --- logging -----------------------------------------------------------------
_c_reset=$'\033[0m'; _c_blue=$'\033[34m'; _c_green=$'\033[32m'; _c_yellow=$'\033[33m'; _c_red=$'\033[31m'
log()  { printf '%s[songmoney]%s %s\n' "$_c_blue" "$_c_reset" "$*" >&2; }
ok()   { printf '%s[ ok ]%s %s\n' "$_c_green" "$_c_reset" "$*" >&2; }
warn() { printf '%s[warn]%s %s\n' "$_c_yellow" "$_c_reset" "$*" >&2; }
die()  { printf '%s[fail]%s %s\n' "$_c_red" "$_c_reset" "$*" >&2; exit 1; }

# --- env loading -------------------------------------------------------------
# Load, in order (later wins only for unset vars): infrastructure/.env.local.example
# (defaults), infrastructure/.env.local, repo-root .env. Values already set in
# the real environment always win (export FOO=... before running).
_load_env_file() {
  local file="$1"
  [ -f "$file" ] || return 0
  # shellcheck disable=SC1090
  set -a; source "$file"; set +a
}
load_env() {
  # Capture pre-set vars so a real environment override is preserved.
  local had_db="${DATABASE_URL:-}"
  _load_env_file "$INFRA_DIR/env.local.example"
  _load_env_file "$INFRA_DIR/.env.local"
  _load_env_file "$REPO_ROOT/.env"
  [ -n "$had_db" ] && DATABASE_URL="$had_db"
  : "${DATABASE_URL:?DATABASE_URL is required (see infrastructure/.env.local.example)}"
  : "${MAINTENANCE_DATABASE_URL:=postgresql://localhost:5432/postgres}"
  : "${R2_MODE:=local-fs}"
  : "${R2_BUCKET:=songmoney-rhythm-dev}"
  : "${R2_LOCAL_DIR:=.localdev/r2}"
  export DATABASE_URL MAINTENANCE_DATABASE_URL R2_MODE R2_BUCKET R2_LOCAL_DIR
}

# --- tool checks -------------------------------------------------------------
have() { command -v "$1" >/dev/null 2>&1; }
need() { have "$1" || die "required tool not found on PATH: $1"; }

docker_up() {
  have docker || return 1
  docker info >/dev/null 2>&1
}

# --- postgres helpers --------------------------------------------------------
# Parse the database name out of a postgres URL (strip query string).
db_name_from_url() {
  local url="$1"
  url="${url%%\?*}"
  printf '%s\n' "${url##*/}"
}

wait_for_pg() {
  local url="$1" tries="${2:-30}"
  local i=0
  until psql "$url" -tAc 'select 1' >/dev/null 2>&1; do
    i=$((i + 1))
    [ "$i" -ge "$tries" ] && return 1
    sleep 1
  done
  return 0
}

# Create the database named in $1 (a full URL) via the maintenance URL, if absent.
ensure_database() {
  local target_url="$1"
  local name; name="$(db_name_from_url "$target_url")"
  [ -n "$name" ] || die "could not parse database name from URL"
  if psql "$MAINTENANCE_DATABASE_URL" -tAc \
      "select 1 from pg_database where datname = '$name'" 2>/dev/null | grep -q 1; then
    log "database '$name' already exists"
  else
    log "creating database '$name'"
    psql "$MAINTENANCE_DATABASE_URL" -v ON_ERROR_STOP=1 -c "create database \"$name\"" >/dev/null
    ok "created database '$name'"
  fi
}

drop_database() {
  local target_url="$1"
  local name; name="$(db_name_from_url "$target_url")"
  [ -n "$name" ] || die "could not parse database name from URL"
  psql "$MAINTENANCE_DATABASE_URL" -v ON_ERROR_STOP=1 \
    -c "select pg_terminate_backend(pid) from pg_stat_activity where datname='$name' and pid<>pg_backend_pid()" \
    >/dev/null 2>&1 || true
  psql "$MAINTENANCE_DATABASE_URL" -v ON_ERROR_STOP=1 -c "drop database if exists \"$name\"" >/dev/null
  ok "dropped database '$name'"
}

# Apply the dev auth shim + the canonical migrations (0001..0010; 0004 is a
# verify-only script and is intentionally skipped) to a DB URL.
# Idempotent: all migrations are written to be safely re-runnable.
apply_schema() {
  local url="$1"
  need psql
  [ -f "$DEV_AUTH_SHIM" ] || die "dev auth shim not found: $DEV_AUTH_SHIM"
  log "applying dev auth shim"
  psql "$url" -v ON_ERROR_STOP=1 -q -f "$DEV_AUTH_SHIM" >/dev/null
  local m
  for m in "$MIGRATIONS_DIR"/0001_init.sql "$MIGRATIONS_DIR"/0002_rls.sql "$MIGRATIONS_DIR"/0003_seed.sql "$MIGRATIONS_DIR"/0005_auth_moderation.sql "$MIGRATIONS_DIR"/0006_economy_rpcs.sql "$MIGRATIONS_DIR"/0007_leaderboards.sql "$MIGRATIONS_DIR"/0008_progression_challenges.sql "$MIGRATIONS_DIR"/0009_campaigns_analytics.sql "$MIGRATIONS_DIR"/0010_account_privacy.sql; do
    [ -f "$m" ] || die "migration missing: $m"
    log "applying $(basename "$m")"
    psql "$url" -v ON_ERROR_STOP=1 -q -f "$m" >/dev/null
  done
  ok "schema applied to $(db_name_from_url "$url")"
}
