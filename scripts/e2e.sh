#!/usr/bin/env bash
# =============================================================================
# scripts/e2e.sh — run the integration + end-to-end test suite (devx)
# =============================================================================
# Creates/uses a test venv at tests/.venv, installs the test dependencies, and
# runs pytest over tests/. The suite:
#   * builds a fresh, isolated TEST database (TEST_DATABASE_URL) from the dev
#     auth shim + migrations, runs it, and drops it;
#   * synthesizes an original audio fixture with ffmpeg;
#   * drives the Phase-1 acceptance pipeline end-to-end and asserts three valid,
#     versioned, deterministic charts + stored assets.
# Tests that need an as-yet-unimplemented component (the worker pipeline / API
# modules) SKIP with a precise reason — they never fake a pass (SPEC §24).
#
#   scripts/e2e.sh                 # whole suite
#   scripts/e2e.sh -k determinism  # pass-through pytest args
# =============================================================================
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_lib.sh"

load_env
need python3
need psql
need ffmpeg

: "${TEST_DATABASE_URL:?TEST_DATABASE_URL is required (see infrastructure/env.local.example)}"
export DATABASE_URL TEST_DATABASE_URL MAINTENANCE_DATABASE_URL
export R2_MODE R2_BUCKET R2_LOCAL_DIR R2_ENDPOINT R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY
export FFMPEG_PATH REPO_ROOT

TESTS_DIR="$REPO_ROOT/tests"
VENV="$TESTS_DIR/.venv"

if [ ! -d "$VENV" ]; then
  log "creating test venv at $VENV (first run)"
  python3 -m venv "$VENV"
  "$VENV/bin/pip" install --quiet --upgrade pip
  log "installing test dependencies"
  "$VENV/bin/pip" install --quiet -r "$TESTS_DIR/requirements.txt"
fi

cd "$REPO_ROOT"
log "running pytest"
exec "$VENV/bin/pytest" "$TESTS_DIR" -v "$@"
