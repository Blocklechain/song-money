# `progression` module (SPEC §9)

Server-authoritative player progression — XP, levels, rank tiers, stars —
mounted at `/progression` by the folder auto-loader. Progression is granted
**only on an ACCEPTED ranked submission** via the award hook (SPEC §9/§16); there
is no write endpoint. Full award rules: `docs/PROGRESSION.md`.

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/progression/me` | required | The caller's own progression |
| GET | `/progression/user/:id` | — | A player's public progression by user id |

Shapes: `@songmoney/contracts` — `ProgressionResponse`, `ProgressionState`,
`RankTier`, `SongStarRecord`, and the award hook `ProgressionAwardEvent` /
`ProgressionAwardResult`.

## The award hook

`awardForAcceptedSubmission(event, now?, store?)` is the single entry point the
**scores** subsystem calls once per accepted submission (see `docs/PROGRESSION.md`
§Hook — the documented rootLevelNeed; the scores module is not rewritten). It:

1. dedupes by `submission_id` (exactly-once; idempotent replay);
2. loads prior state + context + active challenges (store);
3. runs the PURE engines — `award.ts` (XP/level/rank/stars),
   `../achievements/rules.ts` (unlocks), `../challenges/rules.ts` (advances);
4. folds achievement + challenge reward XP back into the grant;
5. persists everything in ONE atomic, idempotent RPC (`award_progression`).

`assertAccepted(outcome)` guards against ever awarding a flagged submission.

## Layout

| File | Role |
|---|---|
| `routes.ts` | Hono router mounted at `/progression`. |
| `service.ts` | Orchestration: the award hook + the `/me` read. |
| `award.ts` | PURE award engine (XP formula, level-up, rank, star delta) — the rules this agent owns. |
| `store.ts` | `ProgressionStore` seam + Supabase impl (reads + the `award_progression` RPC). |

`service.ts` takes an optional `ProgressionStore`, so tests inject an in-memory
fake and exercise the whole award flow without a database.

## What is implemented

- The complete, tested award math (`award.ts`) — difficulty/accuracy/milestone
  XP, replay diminishing, the invertible level curve, rank ladder, best-rating
  star delta (contracts-owned helpers).
- The idempotent, atomic orchestration + persistence (`award_progression`,
  migration 0008) — verified against local Postgres.
- The player-facing reads.

## Scope boundaries / notes for build agents

- **Totals aggregate.** `loadAwardContext` reads `player_progression_totals`
  (maintained by the award RPC). `first_song` / `first_artist` are derived
  best-effort from the distinct counters; a build agent wanting exact
  first-song/first-artist detection should back them with a per-user
  `(user, song)` / `(user, artist)` seen-set (a lightweight table or a
  `select exists` on prior accepted submissions) and pass the flags in. The
  conservative default never over-credits discovery.
- **Concurrency.** XP/stars are applied as deltas in the RPC; level/rank/totals
  use the TS snapshot (single-writer-per-user; self-heals next award). A player
  submits one ranked session at a time, so this is safe in practice (SPEC §16).
- No endpoint mutates progression — the hook is the only writer.
