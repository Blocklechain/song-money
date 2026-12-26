#!/usr/bin/env bash
# =============================================================================
# scripts/setup.sh — one-command, idempotent local environment setup (devx)
# =============================================================================
# Brings up the local backing services and applies the schema so the API, the
# chart-worker, and the integration tests can run. Safe to re-run.
#
#   scripts/setup.sh            # auto: Docker stack if available, else local PG
#   scripts/setup.sh --no-docker   # force the Homebrew-Postgres + local-fs path
#
# Steps:
#   1. load env (infrastructure/.env.local[.example] + repo .env)
#   2. ensure Postgres is reachable (start docker-compose, or use local PG)
#   3. ensure the R2 backend (MinIO bucket, or the filesystem adapter dir)
#   4. create the dev database if absent
#   5. apply the dev auth shim + migrations 0001..0009 (idempotent; 0004 is a
#      verify-only script and is intentionally skipped)
# =============================================================================
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_lib.sh"

FORCE_NO_DOCKER=0
[ "${1:-}" = "--no-docker" ] && FORCE_NO_DOCKER=1

load_env
need psql

# --- 2. Postgres -------------------------------------------------------------
USE_DOCKER=0
if [ "$FORCE_NO_DOCKER" = "0" ] && docker_up; then
  USE_DOCKER=1
  log "Docker is available — starting the docker-compose stack (Postgres + MinIO)"
  docker compose -f "$INFRA_DIR/docker-compose.yml" up -d
else
  if [ "$FORCE_NO_DOCKER" = "1" ]; then
    log "forced no-docker path"
  else
    warn "Docker daemon not reachable — using local Postgres + filesystem R2 adapter"
  fi
fi

log "waiting for Postgres at the maintenance URL"
wait_for_pg "$MAINTENANCE_DATABASE_URL" 30 \
  || die "Postgres is not reachable at $MAINTENANCE_DATABASE_URL
  - Docker path:   docker compose -f infrastructure/docker-compose.yml up -d
  - Homebrew path: brew services start postgresql@16  (then createdb for your user)"
ok "Postgres reachable"

# --- 3. R2 backend -----------------------------------------------------------
if [ "$R2_MODE" = "minio" ]; then
  if [ "$USE_DOCKER" = "1" ]; then
    log "MinIO bucket is provisioned by the docker-compose 'minio-setup' job"
  else
    warn "R2_MODE=minio but Docker is not running; MinIO will be unavailable."
    warn "Set R2_MODE=local-fs in infrastructure/.env.local for the no-docker path."
  fi
else
  log "R2_MODE=local-fs — ensuring filesystem adapter bucket dir"
  ( cd "$REPO_ROOT" && python3 -I "$INFRA_DIR/storage/local_r2_adapter.py" ensure-bucket >/dev/null )
  ok "local-fs R2 bucket ready at $R2_LOCAL_DIR/$R2_BUCKET"
fi

# --- 4 + 5. database + schema ------------------------------------------------
ensure_database "$DATABASE_URL"
wait_for_pg "$DATABASE_URL" 30 || die "cannot connect to the dev database at $DATABASE_URL"
apply_schema "$DATABASE_URL"

ok "setup complete"
cat >&2 <<EOF

Next:
  scripts/seed.sh          # seed a dev artist + player account
  scripts/verify-db.sh     # assert the DB-level invariants (SPEC §19/§23)
  scripts/run-api.sh       # run the Hono API         (http://localhost:${API_PORT:-8787})
  scripts/run-worker.sh    # run the Python chart-worker
  scripts/e2e.sh           # run the integration + end-to-end tests
See docs/LOCAL_DEV.md for the full guide.
EOF
