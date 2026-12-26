# Artist Portal — Analytics dashboard (SPEC §12)

Built by the **analytics portal** build agent. Lives entirely under
`apps/artist-portal/src/app/analytics/` (route + `components/` subfolder). It
reuses the shared scaffold (`useApi` client, session, UI primitives, globals) and
imports every shape from `@songmoney/contracts` — it edits no scaffold file.

## What it renders

- **Filters:** scope selector (whole catalog / a campaign) + date-range presets
  (7/30/90 days, MTD, custom) + granularity (day/week/month).
- **Metric tiles:** gameplay starts, completed plays, completion rate, unique
  listeners, unlocks, repeat plays, impressions, page views, preview plays,
  profile views, campaign participation, Spotify / SoundCloud link clicks — read
  straight off `GET /analytics/summary` (`summary.metrics` + `unique_listeners`).
- **Time series:** small multiples (one single-series facet per metric, own axis,
  one validated hue) over `GET /analytics/timeseries`, with a table view + CSV.
- **Breakdowns:** per-song (incl. difficulty distribution) and per-campaign tables
  over `GET /analytics/songs` and `GET /analytics/campaigns`.

Every figure is a **server aggregate**; the client never sums or derives a total
(SPEC §16). Empty = real zero; failure = the server's real error + retry. Outbound
link clicks are labelled on-platform clicks, never claimed streams/follows/buys.

Charts follow the project dataviz method: a colorblind-safe palette (a single
categorical hue plus an ordinal blue difficulty ramp) chosen for adequate
perceptual contrast in light + dark, defined once as CSS custom properties in
`VizStyles.tsx`, with legend/direct labels, tabular-nums, a table view, and
selected light/dark modes.

## rootLevelNeeds (for the lead's integration pass)

1. **Breakdown service seams are unimplemented.**
   `services/api/src/modules/analytics/service.ts::getSongBreakdown` and
   `getCampaignBreakdown` still `throw AppError.internal(...)`. Until the
   analytics-API agent wires them, the per-song / per-campaign tables and the
   per-song difficulty distribution show an honest error state (they never
   fabricate rows). Summary + time series (artist and campaign scopes) already
   work end-to-end. (This seam is already listed in `PHASE6_SEAMS.md`.)

2. **No song-list DTO in `@songmoney/contracts` for a per-song scope picker.**
   The campaign scope is populated from `GET /campaigns/mine`
   (`CampaignListResponse`, in contracts). A per-song *scope* (summary/timeseries
   at `scope=song`) is reached from the breakdown rows once (1) is wired; the
   songs module's list DTO lives module-locally, not in contracts. If a direct
   song picker is wanted before breakdowns land, expose a song-summary response in
   `packages/contracts` and the dashboard will consume it.

3. **Link-click beacon wiring** (`spotify_link_click` / `soundcloud_link_click`)
   is client-originated via `POST /analytics/events`; the dashboard only displays
   the resulting counts. Already covered by `PHASE6_SEAMS.md §1`.

## Out-of-folder observation (not an analytics change)

`next build` for the portal currently fails its type-check in
`apps/artist-portal/src/app/campaigns/_components/` (`AdvancedCampaignConsole.tsx`,
`test-utils.tsx`, and two `*.test.tsx`) — an `AuthUser` shape drift and a
`noUncheckedIndexedAccess` tuple swap. These are in the campaigns agent's folder.
The analytics folder type-checks clean (0 errors); the portal build cannot go
green until that folder is fixed.
