# `sessions` module (SPEC §16, Phase 4)

Authenticated, chart-bound **ranked gameplay sessions** — the first half of
competitive integrity. A session is opened before a song is played and pins the
attempt to a specific `(user, song, difficulty, chart_version)`; its id is the
join key for the one allowed score submission (`scores` module).

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| POST | `/sessions` | required | Open a ranked session bound to song + difficulty + chart version |
| GET | `/sessions/:id` | required | Read one of the caller's sessions (owner-only) |

Shapes: `RankedSessionStart`, `RankedSession` (`@songmoney/contracts`).

## Binding rule (the core of this module)

`POST /sessions` resolves the **current published chart** for
`(song_id, difficulty)` and rejects the start when the client's `chart_version`
is not the current one (`409 conflict`) — a player is never scored against a
version they did not play (SPEC §16). The resolved `chart_id` is pinned
server-side; the client never supplies it. The response echoes the pinned chart's
`content_hash`, `note_count` and `max_score` so the client can assert its cached
chart matches.

Ranked play is only allowed on **published, non-suspended** songs
(`store.currentPublishedChart` re-enforces the public gate because the
service-role client bypasses RLS).

## Layout

| File | Role |
|---|---|
| `routes.ts` | Hono router (auth required) mounted at `/sessions`. |
| `service.ts` | Orchestration: resolve chart → bind → insert → map. |
| `binding.ts` | PURE binding rules (stale-version / missing-chart), unit-tested. |
| `rate-limit.ts` | Config-driven per-user rate limiter (shared by `sessions` + `scores`). |
| `store.ts` | `SessionStore` seam + Supabase impl (chart resolve + session IO). |

## Rate limiting (implemented)

Per-user session-creation rate limiting (SPEC §16, `docs/LEADERBOARDS.md` §5) is
enforced **first** in `service.startRankedSession`, before any read or insert.
Opening a session is the cheapest way to probe the catalog, so an over-limit
caller is rejected with `429 rate_limited`. Limits are **config, not constants**
(`rate-limit.ts`): `RANKED_SESSION_RATE_LIMIT` / `RANKED_SESSION_RATE_WINDOW_MS`,
with modest fail-closed defaults (30 / 60 s). The limiter is injectable, so the
shared cross-instance store (rootLevelNeed #3) swaps in without a service edit.
`rate-limit.ts` also hosts the submission limiter the `scores` module imports, so
the two gates share one implementation.

## Scope / left to build agents

- **Shared rate-limit store** — the default limiter is an in-process fixed-window
  counter (correct for a single API instance / local dev). A multi-instance
  deployment needs a shared durable limiter (Redis/Postgres) — rootLevelNeed #3,
  `docs/LEADERBOARDS.md` §8.
- Session **expiry / abandonment** (an `open` session never submitted) is a
  housekeeping concern; the dedupe guarantee lives on the submission side
  (`score_submissions.session_id` UNIQUE).

Tests: `binding.test.ts` (bind success, 404 no-chart, 409 stale version),
`rate-limit.test.ts` (fixed-window semantics + config loading),
`service.test.ts` (chart-bound open, stale/missing-chart, owner-only read, 429).
