# `tour` — World Tour board meta (API module)

Server API for the board meta that wraps the rhythm game as gigs.
Design: [`docs/design/world-tour-meta.md`](../../../../../docs/design/world-tour-meta.md).
DB: [`supabase/migrations/0011_world_tour.sql`](../../../../../supabase/migrations/0011_world_tour.sql).

## Endpoints (mounted at `/tour`)

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET  | `/tour/cities` | public | catalog of city boards |
| GET  | `/tour/sync` | yes | bootstrap + read energy + board + unopened chests |
| POST | `/tour/move` | yes | spend 1 Encore, advance (roll computed server-side) |
| POST | `/tour/gig` | yes | resolve a **verified** submission's board reward |
| POST | `/tour/chest/:id/open` | yes | open a chest (server-seeded, disclosed odds) |
| POST | `/tour/milestone` | yes | claim the Nth milestone chest |
| POST | `/tour/travel` | yes | advance to the next city (headliner must be cleared) |

## Design invariants (match economy 0006 / progression 0008)

- **Server-authoritative.** The service never trusts a client grade/score/energy.
  A gig reward is computed from `score_submissions` (the recompute-verified row),
  not from the request body.
- **Math in TS, RPC persists.** `reward.ts` is the pure, tested payout math;
  `store.ts` calls the atomic/idempotent `SECURITY DEFINER` RPCs that only write
  precomputed deltas and dedupe by an idempotency key.
- **XP is not granted here.** Gig XP flows through `award_progression` (0008) on
  the same submission, so a gig is never double-counted.
- **Tokens only via chests** (decision #2): a gig grants Rep + bonus Encores +
  maybe a chest; unlock tokens drop only when a chest is opened, written as
  ordinary `token_transactions` rows so the 0001 ledger stays the balance truth.
- **Light-touch energy** (decision #1): moves cost 1 Encore; catalog free-play is
  un-gated (it lives in other modules, untouched by energy).

## Files

- `reward.ts` — pure payout math (gig reward, roll, chest odds). Fully unit-tested.
- `store.ts` — DB IO seam (`TourStore`); Supabase impl calls the 0011 RPCs.
- `service.ts` — orchestration; computes rewards from verified facts, calls store.
- `routes.ts` — Hono router (auto-mounted at `/tour`).
- `reward.test.ts` — 17 tests locking the math.

## Not yet (later phases)

- PvP-lite endpoints (challenges / ghost races / co-op) — tables + RPCs exist in
  0011; the API + client build in Phase G (v1 scope).
- Client board scene, graphics, audio — Phases B–E.
