#!/usr/bin/env bash
# =============================================================================
# infrastructure/backups/pg_backup.sh — Postgres (Supabase) logical backup
# =============================================================================
# SPEC §19 (financial/ledger tables are the priority to protect) · §21 phase-7
# "backups". Takes a compressed, custom-format pg_dump of the whole database,
# writes it to $BACKUP_DIR with a timestamp + a .sha256 checksum, enforces
# retention, and (optionally) copies it off-box via rclone.
#
# CREDENTIALS ARE TEMPLATED — nothing is committed. The connection string comes
# from the environment ($BACKUP_DATABASE_URL, else $DATABASE_URL). For Supabase,
# use the project's Postgres connection string (Project Settings → Database).
# See env.backup.example. NEVER commit a dump or a real URL (`.gitignore` blocks
# *.sql, *.dump, secrets/, backups output dirs).
#
# Usage:
#   BACKUP_DATABASE_URL="postgresql://postgres:<pw>@db.<ref>.supabase.co:5432/postgres" \
#     ./pg_backup.sh
#
# Env:
#   BACKUP_DATABASE_URL  (or DATABASE_URL)   source DB — REQUIRED
#   BACKUP_DIR           output dir          (default ./backups-out, git-ignored)
#   RETENTION_DAYS       delete dumps older than N days (default 14; 0 disables)
#   RCLONE_REMOTE        optional rclone remote path (e.g. r2:songmoney-backups/pg) for off-box copy
# =============================================================================
set -euo pipefail

URL="${BACKUP_DATABASE_URL:-${DATABASE_URL:-}}"
if [ -z "$URL" ]; then
  echo "[pg_backup] ERROR: set BACKUP_DATABASE_URL (or DATABASE_URL) — see env.backup.example" >&2
  exit 1
fi
command -v pg_dump >/dev/null 2>&1 || { echo "[pg_backup] ERROR: pg_dump not on PATH (install postgresql-client)" >&2; exit 1; }

BACKUP_DIR="${BACKUP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/backups-out}"
RETENTION_DAYS="${RETENTION_DAYS:-14}"
mkdir -p "$BACKUP_DIR"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT="$BACKUP_DIR/songmoney-pg-$STAMP.dump"

echo "[pg_backup] dumping → $OUT" >&2
# -Fc custom format (compressed, supports selective + parallel restore);
# --no-owner/--no-privileges so a restore into a fresh project does not fight
# over Supabase-managed roles.
pg_dump "$URL" -Fc --no-owner --no-privileges -f "$OUT"

# Checksum for integrity verification on restore.
if command -v shasum >/dev/null 2>&1; then
  ( cd "$BACKUP_DIR" && shasum -a 256 "$(basename "$OUT")" > "$(basename "$OUT").sha256" )
elif command -v sha256sum >/dev/null 2>&1; then
  ( cd "$BACKUP_DIR" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256" )
fi
SIZE="$(du -h "$OUT" | cut -f1)"
echo "[pg_backup] ok: $OUT ($SIZE)" >&2

# Off-box copy (3-2-1: keep a copy in a different location). Optional.
if [ -n "${RCLONE_REMOTE:-}" ]; then
  command -v rclone >/dev/null 2>&1 || { echo "[pg_backup] ERROR: RCLONE_REMOTE set but rclone not installed" >&2; exit 1; }
  echo "[pg_backup] copying off-box → $RCLONE_REMOTE" >&2
  rclone copy "$OUT" "$RCLONE_REMOTE" && rclone copy "$OUT.sha256" "$RCLONE_REMOTE" 2>/dev/null || true
fi

# Retention sweep (local dir only; off-box lifecycle is the provider's job).
if [ "$RETENTION_DAYS" -gt 0 ]; then
  echo "[pg_backup] pruning dumps older than ${RETENTION_DAYS}d in $BACKUP_DIR" >&2
  find "$BACKUP_DIR" -type f -name 'songmoney-pg-*.dump*' -mtime "+$RETENTION_DAYS" -print -delete || true
fi

echo "[pg_backup] done" >&2
