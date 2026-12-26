# `unlocks` module (SPEC §10)

Permanent song unlocks, mounted at `/unlocks`. A player spends **one unlock
token** to unlock a published song **forever** — once. Replays never re-charge.

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| POST | `/unlocks` | bearer | Unlock a published song (`UnlockRequest` → `UnlockResponse`) |

Returns `201` on a fresh unlock, `200` on an idempotent replay
(`already_unlocked: true`, no token spent).

## Exactly-once guarantees (no DB transaction wrapper needed)

- `token_transactions.idempotency_key` UNIQUE → the debit applies at most once
  (key `unlock_consume:<user>:<song>` from `spend.ts`).
- `player_song_unlocks (user_id, song_id)` UNIQUE → the unlock exists at most once.
- The `token_accounts` CHECK (`>= 0`), enforced inside `token_tx_apply()`,
  aborts the debit if the bucket is empty.

The debit is written **before** the unlock row; a retry after a partial failure
skips the already-applied debit and completes the unlock. Concurrent requests
converge (one debit, one unlock) because both writes share deterministic unique
keys.

A concurrent spend that empties the bucket between our balance read and the
debit surfaces as the `token_accounts` CHECK (`23514`); the service maps that to
a clean **422 insufficient** (never a 500), and because the aborting INSERT
writes nothing, the balance can never go negative.

## Tests (SPEC §23)

- `spend.test.ts` — pure spend rules (bucket choice, affordability, idempotency
  key).
- `service.behavior.test.ts` — drives the real `unlockSong` against a
  migration-faithful in-memory DB fake (`../wallet/fake-db.ts`): spend-once +
  permanence (replay / re-unlock never re-charges), insufficient-balance
  rejection, free-before-purchased ordering, concurrent-unlock no double-spend
  (same song → one spend; different songs sharing one token → one wins, one
  422), and the balance never going negative under N concurrent requests.

### rootLevelNeed

For strict single-statement atomicity, add a `SECURITY DEFINER` Postgres RPC
`unlock_song(user, song)` (debit + unlock insert in one statement) in a new
migration; `service.ts` would then call `db().rpc("unlock_song", …)`. The
current ordered/idempotent sequence is correct without it.
