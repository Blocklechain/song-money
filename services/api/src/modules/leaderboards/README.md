# `leaderboards` module (SPEC §16, §21 Phase 4)

Ranked reads + leaderboard moderation. Powers both the in-game boards and the
public read-only leaderboard website (SPEC §2C). Rankings come from
`leaderboard_entries` (best score per user per chart) and include only
**accepted, non-flagged** submissions on **published** songs — flagged, removed
and suspicious entries are hidden (SPEC §16), and scores on non-published songs
never surface (SPEC §8). Both gates are the pure `visibility.ts` rule.

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/leaderboards` | public | Ranked page for a scope: `global` / `song` / `difficulty` |
| GET | `/leaderboards/players/:handle` | public | Public player profile (aggregate stats + best entries) — `/player/:handle` is an accepted alias |
| POST | `/leaderboards/moderation` | admin | Flag / unflag / remove / restore a ranked submission |

Shapes: `LeaderboardQuery`, `LeaderboardEntry`, `LeaderboardResponse`,
`PlayerProfile`, `PlayerProfileStats`, `PlayerBestEntry`,
`LeaderboardModerationRequest`, `LeaderboardModerationResult`.

## Scopes & binding

- `global` — top single-chart performances across the catalog.
- `song` — best scores for one song (`song_id` required).
- `difficulty` — best scores for one song at one difficulty (`song_id` +
  `difficulty` required); `chart_version` optionally pins a historic version,
  otherwise the current published version is ranked (SPEC §16: compare like with
  like). The ranked version is echoed in the response.

Ranks are **1-based and dense over the whole set** so page 2 continues the
numbering; `around_user` centers a "players near me" window. Pagination uses the
same opaque offset cursor as the catalog (SPEC §20).

## Moderation + published-only visibility

A row is shown on a public board only when its best submission is NOT flagged AND
its song is published — the pure `visibility.ts` rule (`toRankableRows` /
`isRankable`), applied by `store.rankableRows` and the profile best-entries read:

- **Flagged/removed/suspicious** — visibility is driven by
  `score_submissions.flagged`. `flag`/`remove` set it true (hidden from every
  ranking); `unflag`/`restore` set it false. Suspicious scores are auto-flagged
  by the scores module, so they drop out here too. The flag/remove-vs-reveal
  decision is the pure `flaggedAfter`.
- **Published-only** — an entry whose song is not `published` (processing /
  ready / failed / unpublished / removed) is dropped (`isPublished`), so taking a
  song down also pulls its scores from every board (SPEC §8).

## Layout

| File | Role |
|---|---|
| `routes.ts` | Hono router (public reads + admin moderation) at `/leaderboards`. |
| `service.ts` | Orchestration: rank a page, assemble a profile. |
| `query.ts` | PURE ranking / dense ranks / offset cursor / "near me" window. |
| `visibility.ts` | PURE visibility+scope rule: drop flagged submissions + non-published songs; `inScope`. |
| `moderation.ts` | PURE flag decision + `moderateEntry` (visibility flip). |
| `store.ts` | `LeaderboardStore` seam + Supabase impl (batched visible reads). |

## Scope / left to build agents

- The **public leaderboard website** (`apps/leaderboards`, Next.js) is a separate
  surface owned by the public-leaderboards build agent; it consumes these
  endpoints. This module is the API only.
- `global` as a per-**player** aggregate (vs per-performance) and a **precomputed
  per-chart engagement/ranking aggregate** for scale are rootLevelNeeds
  (docs/LEADERBOARDS.md); the in-memory cap (`LEADERBOARD_CAP`) is the interim
  bound.
- A durable `moderation_actions` audit row for leaderboard actions needs a new
  `action` enum value (migration not owned here) — rootLevelNeed; the visibility
  flip is applied now and the action is logged.

Tests: `query.test.ts` (dense ranks, cursor round-trip, near-me window),
`visibility.test.ts` (flagged + non-published dropped, scope filter),
`moderation.test.ts` (flag decision + visibility flip + 404), `service.test.ts`
(ranking order + pagination, per-song/per-difficulty scoping + chart-version
echo, flagged hidden, published-only — end-to-end over a fake store).
