# infrastructure/backups/ — backup & restore

SPEC §19 (protect financial/ledger tables first) · §15 (masters are
irreplaceable) · §21 phase-7 "backups". Owner: Phase-7 Ops agent. The scripts
here are runnable with **templated credentials** — nothing secret is committed.

| File | What |
|---|---|
| `pg_backup.sh` | `pg_dump` (custom format + checksum) of the Supabase Postgres DB, retention sweep, optional off-box copy. |
| `pg_restore.sh` | Verified restore into a target DB, with destructive-op guards. The restore half of the drill. |
| `r2_backup.sh` | `rclone` cross-location copy of the R2 **masters** prefix. |
| `env.backup.example` | Credential template — copy outside git, fill with owner values. |

## Strategy

### Postgres (Supabase) — the authoritative store
- **Managed PITR (primary):** Supabase provides automated daily backups +
  point-in-time recovery on paid plans. **GATED** — the owner enables PITR in
  the Supabase dashboard and chooses the retention window (recommend ≥ 7 days;
  longer for the financial tables). This is the first line of defense.
- **Logical dumps (secondary, portable):** `pg_backup.sh` runs `pg_dump -Fc`
  on a schedule (cron / CI nightly) so there is a provider-independent copy that
  can be restored anywhere. Keep ≥ 14 daily locally (`RETENTION_DAYS`) and copy
  each off-box (`RCLONE_REMOTE`) for the 3-2-1 rule.
- **Priority tables (SPEC §10/§19):** `token_accounts`, `token_transactions`,
  `purchase_transactions`, `entitlements`, `player_song_unlocks`,
  `score_submissions`, `leaderboard_entries`. These are append-only ledgers /
  money state — a lost or rolled-back row is a real financial discrepancy, so
  they set the RPO. A full-DB dump covers them; do not dump them in isolation
  (referential integrity).

### R2 object storage
- **Masters** (`masters/` prefix) are irreplaceable user uploads → enable
  **Object Versioning** + a lifecycle policy on the bucket (**GATED**, console),
  and run `r2_backup.sh` to copy them to a second location. `copy` (not sync)
  so a source deletion never propagates to the DR copy.
- **Derived assets** (transcodes, previews, charts) are regenerable from the
  master by re-running the processing pipeline — they do **not** need DR backup,
  only the versioning that protects against accidental overwrite.

### Targets (RPO / RTO) — owner to ratify
- Ledger/financial data: **RPO ≤ 24h** (nightly dump) with PITR narrowing it to
  minutes; **RTO ≤ 2h** to a restored scratch DB.
- Masters: **RPO = at-upload** (versioning is immediate); **RTO** bounded by the
  cross-location copy cadence.

## Run it

```bash
# load templated creds (kept OUTSIDE git)
set -a; . secrets/backup.env; set +a

# nightly dump + off-box copy + retention
./infrastructure/backups/pg_backup.sh

# masters DR copy
./infrastructure/backups/r2_backup.sh
```

## Restore drill (a backup is NOT done until this passes — SPEC §21)
1. Take/choose a recent dump from `BACKUP_DIR`.
2. Restore into a **scratch** DB (never prod):
   ```bash
   TARGET_DATABASE_URL="postgresql://localhost:5432/songmoney_restore_test" \
     CONFIRM=restore ./infrastructure/backups/pg_restore.sh \
       ./infrastructure/backups/backups-out/songmoney-pg-<stamp>.dump
   ```
   The script verifies the `.sha256` before restoring.
3. Post-restore checks (prove the data is usable, not just present):
   - row counts match the source for the priority tables above;
   - `supabase/migrations/0004_verify.sql` runs clean against the restored DB;
   - a spot-check of the latest `purchase_transactions` / `token_transactions`
     rows and one `leaderboard_entries` best matches production.
4. Record the drill date + result in `docs/appstore/RELEASE_CHECKLIST.md` §5.

## Hard rules
- No dumps, archives, or credentials committed — the local `.gitignore` blocks
  `backups-out/`, `*.dump`, `*.sql`, `secrets/`, and `*.env` (except the
  template). Backups live in the owner's provider / off-box location.
- `pg_restore.sh` refuses to run without `CONFIRM=restore`, and refuses a
  production-looking target without `ALLOW_PROD=yes`.
- Enabling Supabase PITR, creating the R2 lifecycle/versioning policy, and
  provisioning the off-box destination are **GATED** owner steps (real accounts).
