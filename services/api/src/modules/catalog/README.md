# `catalog` module (SPEC §8)

Public song discovery, mounted at `/catalog` by the folder auto-loader. Returns
only **published, non-suspended** songs. Auth is **optional**: anyone can browse;
a valid bearer token personalizes per-song unlock status.

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/catalog` | optional | Browse / search / filter / sort published songs (paginated) |
| GET | `/catalog/:id` | optional | Full public detail for one published song |
| GET | `/catalog/:id/preview` | — | The artist-uploaded preview-clip reference (SPEC §13) |

Shapes come from `@songmoney/contracts`: `CatalogQuery`, `CatalogSong`,
`CatalogListResponse`, `CatalogSongDetail`, `SongPreviewResponse`,
`PopularityIndicator`, `DifficultyAvailability`.

## Layout

| File | Role |
|---|---|
| `routes.ts` | Hono router (optional auth) mounted at `/catalog`. |
| `service.ts` | Orchestration only — calls the store, then the pure layer. |
| `store.ts` | `CatalogStore` seam + Supabase impl (all DB + storage IO). |
| `query.ts` | PURE: visibility gate, search, filters, sort, pagination, cards. |
| `popularity.ts` | PURE: engagement aggregation + popularity / trending scores. |

`service.ts` takes an optional `CatalogStore`, so tests inject an in-memory fake
and exercise the full behaviour without a database.

## What is implemented

- **Published-only visibility** — only `status='published'` songs whose artist
  is **not suspended** are returned (the store pre-filters at the DB and the
  pure `isPublic` gate re-enforces it; service-role bypasses RLS, so the gate
  lives in code to match the `songs_public_read` / `artist_profiles_public_read`
  policies).
- **Search** over **title + artist display name** (case-insensitive).
- **Filters:** `genre`, `difficulty` (availability), `artist_id`, `free_to_unlock`,
  `unlocked` (per caller), `campaign_id` reserved (see below).
- **Sorts:** `trending` (default), `newest`, `most_played`, `popularity`,
  `title`, `artist`. Engagement sorts rank the candidate set from **legitimate**
  signals — distinct players, windowed recent plays, server-validated completed
  plays, completion rate — aggregated from `gameplay_sessions` + `score_submissions`
  by `popularity.ts::aggregateEngagement`. Anti-manipulation (SPEC §8/§16):
  distinct-player & completion weighting, log-damped play volume, a "play" is a
  real gameplay session (never a catalog hit), a "completed play" is a validated
  submission. With no gameplay yet the indicator degrades, not silently, to a
  recency `new/rising` signal.
- **Cursor pagination** (SPEC §20) via an opaque offset cursor (engagement sorts
  rank across the whole set, so a single-column keyset cursor is not possible).
  URLs are resolved for the returned page only.
- **Per-caller unlock status**, available difficulties, cover + preview URLs,
  and `CatalogSongDetail` with external links + full visualizer config.
- **Preview** — `GET /catalog/:id/preview` issues a presigned/CDN URL for the
  artist-uploaded preview asset (SPEC §13); 404 when the song is not public or
  has no preview asset.

## Notes / scope boundaries

- `free_to_unlock` reflects a song in an **active** free-unlock campaign
  (`campaign_songs.free_unlock` + `campaigns.status='active'`). Campaign
  scheduling/auto-activation is Phase 6; until a campaign is active the flag is
  simply false (correct, not a placeholder).
- `campaign_id` filtering is accepted in the contract; wiring the per-campaign
  tracklist read belongs with the Phase-6 campaign subsystem (it owns
  `campaign_songs`). It is a no-op filter here rather than a fake.
- **Scale:** the candidate scan is capped (`store.ts::CANDIDATE_CAP`) and
  engagement is aggregated in memory. For a large published catalog this wants a
  precomputed per-song engagement aggregate (materialized view / table) refreshed
  by the Phase-4 gameplay subsystem — see the delivery `rootLevelNeeds`.

Tests: `query.test.ts` (filter/search/sort/visibility/cursor), `service.test.ts`
(visibility, per-caller unlock, preview, detail, pagination over a fake store),
`popularity.test.ts` (indicator bounds + engagement aggregation + trending).
