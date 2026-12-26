#!/usr/bin/env bash
# =============================================================================
# infrastructure/backups/pg_restore.sh — restore a pg_dump into a target DB
# =============================================================================
# SPEC §21 phase-7 "backups" — a backup policy is NOT done until a restore has
# been tested. This is the restore half of the drill: verify the dump's
# checksum, then restore it into a target database.
#
# SAFETY GUARDS (destructive op):
#   * You must pass the dump file as $1.
#   * TARGET_DATABASE_URL must be set explicitly (never defaults to prod).
#   * The script REFUSES to run unless CONFIRM=restore is set.
#   * If the target URL looks like a production host (contains "supabase.co" or
#     matches $PROD_HOST_MATCH), it additionally requires ALLOW_PROD=yes.
#
# Usage (recommended: restore into a scratch DB and compare — the drill):
#   TARGET_DATABASE_URL="postgresql://localhost:5432/songmoney_restore_test" \
#   CONFIRM=restore ./pg_restore.sh ./backups-out/songmoney-pg-<stamp>.dump
# =============================================================================
set -euo pipefail

DUMP="${1:-}"
if [ -z "$DUMP" ] || [ ! -f "$DUMP" ]; then
  echo "[pg_restore] ERROR: pass the dump file as the first argument" >&2
  exit 1
fi
URL="${TARGET_DATABASE_URL:-}"
if [ -z "$URL" ]; then
  echo "[pg_restore] ERROR: set TARGET_DATABASE_URL (restore target) — never defaults to prod" >&2
  exit 1
fi
if [ "${CONFIRM:-}" != "restore" ]; then
  echo "[pg_restore] REFUSING: set CONFIRM=restore to proceed (this overwrites the target DB)" >&2
  exit 1
fi
PROD_HOST_MATCH="${PROD_HOST_MATCH:-supabase.co}"
if printf '%s' "$URL" | grep -qi "$PROD_HOST_MATCH"; then
  if [ "${ALLOW_PROD:-}" != "yes" ]; then
    echo "[pg_restore] REFUSING: target looks like production ($PROD_HOST_MATCH). Set ALLOW_PROD=yes only for a real recovery." >&2
    exit 1
  fi
  echo "[pg_restore] WARNING: restoring into a PRODUCTION-looking target." >&2
fi
command -v pg_restore >/dev/null 2>&1 || { echo "[pg_restore] ERROR: pg_restore not on PATH" >&2; exit 1; }

# Verify integrity before touching the target.
CK="$DUMP.sha256"
if [ -f "$CK" ]; then
  echo "[pg_restore] verifying checksum" >&2
  if command -v shasum >/dev/null 2>&1; then ( cd "$(dirname "$DUMP")" && shasum -a 256 -c "$(basename "$CK")" )
  elif command -v sha256sum >/dev/null 2>&1; then ( cd "$(dirname "$DUMP")" && sha256sum -c "$(basename "$CK")" ); fi
else
  echo "[pg_restore] WARNING: no .sha256 alongside the dump — integrity not verified" >&2
fi

echo "[pg_restore] restoring $DUMP → $URL" >&2
# --clean --if-exists so a re-run into a non-empty scratch DB is idempotent;
# --no-owner/--no-privileges to match the dump flags on a fresh project.
pg_restore --clean --if-exists --no-owner --no-privileges --exit-on-error -d "$URL" "$DUMP"

echo "[pg_restore] done — now run the post-restore checks (see README.md §Restore drill)" >&2
