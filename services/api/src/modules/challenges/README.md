# `challenges` module (SPEC §9 retention)

Daily + weekly challenges, mounted at `/challenges`. Challenges rotate on
**server time** (deterministic — no gambling, no loot boxes), count only from
accepted submissions, and grant cosmetic/noncompetitive rewards. **Progress is
advanced only by the progression award hook** (the atomic `award_progression`
RPC); this module is read-only. Rules: `docs/PROGRESSION.md`.

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/challenges` | optional | The current daily + weekly challenge(s) + progress |

`server_time` is echoed so a client shows an accurate countdown without trusting
its own clock. Shapes: `@songmoney/contracts` — `ChallengesResponse`,
`Challenge`, `ChallengeProgress`, `ChallengeKind`, `ChallengePeriod`,
`ChallengeAdvance`.

## Layout

| File | Role |
|---|---|
| `routes.ts` | Hono router (optional auth) mounted at `/challenges`. |
| `service.ts` | Resolves the active challenges + overlays the caller's progress. |
| `rotation.ts` | PURE: deterministic daily/weekly selection from a fixed pool + UTC period keys/windows. |
| `rules.ts` | PURE: `challengeIncrement` + `advanceChallenge` (award-time). |
| `store.ts` | `ChallengeStore` seam + Supabase impl (reads `challenge_progress`). |

## What is implemented

- Deterministic rotation (`rotation.ts`) — FNV-1a over a UTC period key into a
  fixed daily/weekly pool, with ISO-week math and UTC window boundaries (tested
  in `rotation.test.ts`).
- The pure advance/completion rule the award hook calls (one-time reward on the
  target-crossing transition).
- The read endpoint with per-player progress.

## Notes for build agents

- `distinct_artists` needs per-window set tracking (the `new_artist` fact the
  store resolves); the live store currently returns conservative facts (never
  over-credits). Back it with a `(user, challenge_window, artist)` seen-set when
  wiring the live award path.
- Challenge instances are cached in the `challenges` table by the award RPC the
  first time a player makes progress; the rotation is the source of truth, so the
  table is a convenience for FK + public reads, never authoritative.
- To change the pools/cadence, edit `rotation.ts` — the rest derives from it.
