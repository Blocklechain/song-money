#!/usr/bin/env bash
# =============================================================================
# scripts/teardown.sh — tear down the local environment (idempotent) (devx)
# =============================================================================
# Drops the dev + test databases and (optionally) stops the docker stack and
# removes the filesystem R2 adapter data. Safe to re-run.
#
#   scripts/teardown.sh             # drop dev+test DBs, stop docker if present
#   scripts/teardown.sh --purge     # also delete the local-fs R2 data + venvs
# =============================================================================
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_lib.sh"

load_env
need psql

PURGE=0
[ "${1:-}" = "--purge" ] && PURGE=1

if wait_for_pg "$MAINTENANCE_DATABASE_URL" 3; then
  drop_database "$DATABASE_URL" || true
  [ -n "${TEST_DATABASE_URL:-}" ] && drop_database "$TEST_DATABASE_URL" || true
else
  warn "maintenance Postgres not reachable — skipping DB drops"
fi

if docker_up && [ -f "$INFRA_DIR/docker-compose.yml" ]; then
  log "stopping docker-compose stack"
  docker compose -f "$INFRA_DIR/docker-compose.yml" down || true
fi

if [ "$PURGE" = "1" ]; then
  log "purging local-fs R2 data and venvs"
  rm -rf "$REPO_ROOT/${R2_LOCAL_DIR:-.localdev/r2}" "$REPO_ROOT/.localdev" 2>/dev/null || true
  rm -rf "$REPO_ROOT/tests/.venv" "$REPO_ROOT/services/chart-worker/.venv" 2>/dev/null || true
  ok "purged"
fi

ok "teardown complete"
