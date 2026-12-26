#!/usr/bin/env bash
# =============================================================================
# scripts/dev-up.sh — one command to get a working local environment (devx)
# =============================================================================
# Runs setup + seed, then prints exactly how to start the API and the worker.
# Idempotent; safe to re-run.
#
#   scripts/dev-up.sh
#   scripts/dev-up.sh --no-docker
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/_lib.sh"

"$HERE/setup.sh" "$@"
"$HERE/seed.sh"

load_env
cat >&2 <<EOF

$(ok 'local environment is up')

  API    : scripts/run-api.sh       -> http://localhost:${API_PORT:-8787}/health
  worker : scripts/run-worker.sh    (run in a second terminal)
  verify : scripts/verify-db.sh     (DB invariant checks, SPEC §19/§23)
  tests  : scripts/e2e.sh           (integration + end-to-end)

docs/LOCAL_DEV.md has the full guide.
EOF
