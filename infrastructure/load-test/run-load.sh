#!/usr/bin/env bash
# =============================================================================
# infrastructure/load-test/run-load.sh — run the API load test (SPEC §20/§21)
# =============================================================================
# Prefers k6 (hot_paths.js) when installed; otherwise falls back to the
# zero-dependency Node driver (loadtest.mjs). Writes a JSON/summary result and
# the headline numbers to stdout.
#
# SAFETY (GATED): defaults to the LOCAL API. Point BASE_URL at staging for a
# real load window; NEVER at a live production user-facing stack without the
# owner's explicit authorization (infrastructure/load-test/README.md).
#
# Usage:
#   ./run-load.sh                         # smoke (health only), local
#   PROFILE=reads ./run-load.sh           # public reads + health
#   PROFILE=hot AUTH_TOKEN=<jwt> SONG_ID=<uuid> ./run-load.sh
#
# Env: BASE_URL (default http://localhost:8787), PROFILE (smoke|reads|hot),
#      VUS, DURATION_S, AUTH_TOKEN, SONG_ID, DIFFICULTY, CHART_VERSION.
# =============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_URL="${BASE_URL:-http://localhost:8787}"
PROFILE="${PROFILE:-smoke}"
VUS="${VUS:-20}"
DURATION_S="${DURATION_S:-30}"
OUT_DIR="${OUT_DIR:-$HERE/results}"
mkdir -p "$OUT_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"

echo "[run-load] target=$BASE_URL profile=$PROFILE vus=$VUS duration=${DURATION_S}s" >&2

# Fail fast with a clear message if the target is not reachable.
if ! curl -fsS -m 3 "$BASE_URL/health/live" >/dev/null 2>&1; then
  echo "[run-load] ERROR: $BASE_URL/health/live is not reachable — is the API running?" >&2
  echo "[run-load]   start it with: scripts/run-api.sh" >&2
  exit 1
fi

if command -v k6 >/dev/null 2>&1 && [ "$PROFILE" = "hot" -o "$PROFILE" = "reads" ]; then
  echo "[run-load] using k6 (hot_paths.js)" >&2
  exec k6 run \
    -e BASE_URL="$BASE_URL" -e VUS="$VUS" -e DURATION="${DURATION_S}s" \
    -e AUTH_TOKEN="${AUTH_TOKEN:-}" -e SONG_ID="${SONG_ID:-}" \
    -e DIFFICULTY="${DIFFICULTY:-normal}" -e CHART_VERSION="${CHART_VERSION:-1}" \
    --summary-export="$OUT_DIR/k6-$PROFILE-$STAMP.json" \
    "$HERE/hot_paths.js"
else
  [ "$PROFILE" != "smoke" ] && ! command -v k6 >/dev/null 2>&1 && \
    echo "[run-load] k6 not found — using the Node fallback driver (loadtest.mjs)" >&2
  OUT="$OUT_DIR/node-$PROFILE-$STAMP.json"
  BASE_URL="$BASE_URL" PROFILE="$PROFILE" VUS="$VUS" DURATION_S="$DURATION_S" \
    AUTH_TOKEN="${AUTH_TOKEN:-}" SONG_ID="${SONG_ID:-}" \
    DIFFICULTY="${DIFFICULTY:-normal}" CHART_VERSION="${CHART_VERSION:-1}" \
    node "$HERE/loadtest.mjs" | tee "$OUT"
  echo "[run-load] wrote $OUT" >&2
fi
