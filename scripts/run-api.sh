#!/usr/bin/env bash
# =============================================================================
# scripts/run-api.sh — run the Hono REST API locally (devx)
# =============================================================================
# Loads the local env and starts services/api in watch mode (tsx). Installs
# workspace deps on first run. The API mounts every src/modules/<name>/ folder;
# until backend agents add those, only /health is served (SPEC §17).
#
#   scripts/run-api.sh            # dev watch mode
#   scripts/run-api.sh --build    # production-style: build + node dist
# =============================================================================
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_lib.sh"

load_env
need node
need npm

# Export the variables the API's env loader (services/api/src/env.ts) reads.
export NODE_ENV LOG_LEVEL API_HOST API_PORT API_BASE_URL API_CORS_ORIGINS
export SUPABASE_URL SUPABASE_ANON_KEY SUPABASE_SERVICE_ROLE_KEY
export R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_ENDPOINT R2_BUCKET
export R2_PUBLIC_BASE_URL R2_PRESIGN_TTL_SECONDS
export UPLOAD_MAX_AUDIO_BYTES UPLOAD_MAX_ARTWORK_BYTES UPLOAD_ALLOWED_AUDIO_TYPES UPLOAD_ALLOWED_ARTWORK_TYPES
export SUPER_UPLOAD_MAX_TRACKS SUPER_UPLOAD_MAX_TOTAL_BYTES SUPER_UPLOAD_MAX_TRACK_BYTES SUPER_UPLOAD_MAX_CONCURRENCY

cd "$REPO_ROOT"
if [ ! -d node_modules ]; then
  log "installing workspace dependencies (first run)"
  npm install
fi

if [ "${1:-}" = "--build" ]; then
  log "building @songmoney/* workspaces"
  npm run build
  log "starting API (node dist) on $API_HOST:$API_PORT"
  exec npm run start --workspace services/api
else
  log "starting API (tsx watch) on $API_HOST:$API_PORT"
  exec npm run dev --workspace services/api
fi
