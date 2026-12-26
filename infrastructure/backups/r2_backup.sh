#!/usr/bin/env bash
# =============================================================================
# infrastructure/backups/r2_backup.sh — off-location copy of R2 master uploads
# =============================================================================
# SPEC §15/§19 — uploaded MASTERS are irreplaceable user content; derived assets
# (transcodes/previews/charts) are regenerable from the master, so this copies
# the master prefix to a second location (3-2-1 rule). Enable Object Versioning +
# a lifecycle policy on the bucket itself (console step, see README.md); this
# script adds the cross-location copy.
#
# Uses rclone (vendor-neutral S3-compatible; works with Cloudflare R2). Creds are
# TEMPLATED — configure an rclone remote for the source R2 and the destination;
# nothing is committed. See env.backup.example.
#
# Usage:
#   R2_SRC_REMOTE=r2src:songmoney-rhythm \
#   R2_DST_REMOTE=offsite:songmoney-rhythm-dr \
#   MASTER_PREFIX=masters/ ./r2_backup.sh
# =============================================================================
set -euo pipefail

SRC="${R2_SRC_REMOTE:-}"
DST="${R2_DST_REMOTE:-}"
PREFIX="${MASTER_PREFIX:-masters/}"
if [ -z "$SRC" ] || [ -z "$DST" ]; then
  echo "[r2_backup] ERROR: set R2_SRC_REMOTE and R2_DST_REMOTE (rclone remotes) — see env.backup.example" >&2
  exit 1
fi
command -v rclone >/dev/null 2>&1 || { echo "[r2_backup] ERROR: rclone not installed (brew install rclone)" >&2; exit 1; }

echo "[r2_backup] sync $SRC/$PREFIX → $DST/$PREFIX (masters only)" >&2
# copy (not sync-delete) so a deletion on the source never propagates to the DR
# copy — masters are append-only from a backup standpoint. --immutable guards
# against silent content changes under a reused key.
rclone copy "$SRC/$PREFIX" "$DST/$PREFIX" \
  --immutable \
  --transfers 8 --checkers 16 \
  --stats-one-line --stats 30s \
  ${RCLONE_EXTRA_ARGS:-}

echo "[r2_backup] done" >&2
