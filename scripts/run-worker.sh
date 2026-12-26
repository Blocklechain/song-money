#!/usr/bin/env bash
# =============================================================================
# scripts/run-worker.sh — run the Python chart-worker locally (devx)
# =============================================================================
# Creates/uses a venv at services/chart-worker/.venv, installs the worker's
# dependencies (librosa, numpy, soundfile, boto3, psycopg, pydantic) on first
# run, and launches the worker against the local Postgres job queue + R2 backend.
#
#   scripts/run-worker.sh          # continuous poll loop
#   scripts/run-worker.sh --once   # single poll cycle then exit (CI/tests)
#
# NOTE (Phase-1 status): the worker's run loop + pipeline step bodies are owned
# by the audio-processing build agent and are currently NotImplementedError in
# the foundation. Until they land, this launches the real worker, which will
# report that the loop is not yet implemented. This script does NOT substitute a
# fake pipeline (SPEC §24).
# =============================================================================
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_lib.sh"

load_env
need python3

export DATABASE_URL LOG_LEVEL FFMPEG_PATH
export R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_ENDPOINT R2_BUCKET R2_PUBLIC_BASE_URL
export JOB_WORKER_POLL_INTERVAL_SECONDS JOB_WORKER_BATCH_SIZE
export JOB_WORKER_VISIBILITY_TIMEOUT_SECONDS JOB_WORKER_MAX_ATTEMPTS

WORKER_DIR="$REPO_ROOT/services/chart-worker"
VENV="$WORKER_DIR/.venv"

if [ ! -d "$VENV" ]; then
  log "creating worker venv at $VENV (first run)"
  python3 -m venv "$VENV"
  "$VENV/bin/pip" install --quiet --upgrade pip
  log "installing worker dependencies (this can take a few minutes: librosa, numpy...)"
  "$VENV/bin/pip" install --quiet -r "$WORKER_DIR/requirements.txt"
  "$VENV/bin/pip" install --quiet -e "$WORKER_DIR"
fi

cd "$WORKER_DIR"
log "starting chart-worker"
exec "$VENV/bin/chart-worker" "$@"
