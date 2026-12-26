# `analytics` module (SPEC §12) — Phase-6 foundation

Artist analytics. Mounted at `/analytics` by the folder auto-loader.

## What is DONE (foundation)
- **Contracts** (`@songmoney/contracts`): `AnalyticsEventKind` (canonical, the single source
  of truth for `analytics_events.event_type`), `AnalyticsEventInput` (ingest, never a total),
  `AnalyticsEvent`, `AnalyticsMetricKind` + `EVENT_KIND_TO_METRIC`, `AnalyticsAggregate`,
  `AnalyticsDateRange`/`AnalyticsGranularity`, `AnalyticsTimeSeries(+Point)`, `AnalyticsSummary`,
  `SongAnalyticsBreakdown`, `CampaignAnalyticsBreakdown`, the query/response DTOs, and the pure
  shared fold `foldEventsToAggregate` + `completionRate`.
- **The emit seam** (`emit.ts`): `emitAnalyticsEvent(input, userId)` / `emitAnalyticsEvents(...)`.
  Fire-and-forget, server-stamped, never throws — the thin helper EVERY OTHER flow calls to
  record a fact. Call sites are rootLevelNeeds (see `docs/PHASE6_SEAMS.md`).
- **Ingest (live):** `POST /analytics/events` — one server-stamped occurrence.
- **Reads (live):** `GET /summary` + `GET /timeseries` — owner-scoped, gap-free zero-filled
  buckets. Headline counts come from the stored `analytics_aggregates`, and when those are
  empty for the range (the async roll-up has not run yet) the service folds the counts ON THE
  FLY from the raw `analytics_events` stream (`store.rawCounts`, UTC bucketing identical to the
  roll-up), so a read is NEVER silently zero before aggregation runs. Unique listeners are
  always counted from the raw stream (service-role), never surfaced per user.
- **Pure rules** (`rules.ts`): day enumeration, period bucketing, aggregate summarize.
- **Migration 0009:** `analytics_events.event_type` CHECK aligned to the canonical kinds; the
  async roll-up RPC `aggregate_analytics(day)` (SECURITY DEFINER).

## What the analytics-api BUILD AGENT filled (DONE)
- **Per-song / per-campaign breakdowns (live):** `GET /songs` + `GET /campaigns`.
  `service.getSongBreakdown` / `getCampaignBreakdown` are implemented (no longer stubs):
  - Headline counts (`gameplay_starts`, `completed_plays`, `unlocks`) + `completion_rate`
    fold from the stored `analytics_aggregates` (scope `song` / `campaign`) so a breakdown
    row reconciles with the summary tiles. `unique_listeners` is a distinct-`play_start`-user
    COUNT from the raw stream (service-role), never surfaced per user.
  - `difficulty_distribution`, `score_distribution` (default 200k-wide bands) and
    `average_score` are derived from the ACCEPTED (`flagged = false`) `score_submissions`
    joined to `gameplay_sessions.difficulty` — the authoritative recompute (SPEC §16).
    Flagged plays never enter artist analytics. The store's `songPlayStats` returns
    `{song_id, difficulty, score}` only — **no acting user id** (no PII, SPEC §12).
  - A per-campaign row nests the per-song breakdown of its tracklist (ordered).
  - Both reads are **owner-scoped** (`assertScopeOwned`): `forbidden` for another artist's
    subject, `not_found` for a missing one.
- **Batch ingest (live):** `POST /events/batch` `{ events: [...] }` (≤500). Identical events
  in the batch are de-duplicated server-side (`rules.dedupeEvents` — SPEC §20) so a retried /
  double-fired beacon never double-counts; the ack returns `{ recorded, deduped, occurred_at }`.
  The single `POST /events` is unchanged. `service.recordEvents` folds dedupe + `emitAnalyticsEvents`.
- **Pure helpers added** (`rules.ts`): `dedupeEvents` / `canonicalEventKey`,
  `difficultyDistribution`, `scoreDistribution` (+ `DEFAULT_SCORE_BANDS`), `meanScore`.

## Still a lead/ops seam (rootLevelNeed, unchanged)
- A light scheduled trigger (or lazy call) invoking `service.aggregateDay(day)` →
  `aggregate_analytics` to pre-roll aggregates (SPEC §20). This is a PERFORMANCE optimization
  only, not a correctness dependency: the summary/timeseries reads fall back to on-the-fly raw
  folding (`store.rawCounts`) when a range has no stored aggregates, so counts are correct with
  or without the roll-up — the roll-up just makes large-range reads cheaper (§17).
- The `emitAnalyticsEvent` call sites are now WIRED (lead integration pass, PHASE6 §1):
  `catalog` emits `impression`/`page_view`/`song_preview`; `unlocks` emits `unlock` (carrying
  the covering `campaign_id` on a free unlock); `sessions` emits `play_start`; `scores` emits
  `play_complete` + `repeat_play` on an accepted submission; `campaigns/participation.ts` emits
  `campaign_participation`. Spotify/SoundCloud link clicks fire from the Godot client to
  `POST /analytics/events`. See `docs/PHASE6_SEAMS.md §1`.

## Hard rules honored
- SERVER IS THE SOLE AUTHORITY: the ingest carries a kind + subject ids + non-identifying
  props only — never a count/total. All counts/rates/averages are computed server-side from
  the raw stream. Raw `analytics_events` are service-role only (RLS, 0002) — never public.
  Aggregates are privacy-safe counts, never per-user rows (SPEC §12).
- Analytics never claim an outbound link click CAUSED a stream/follow/purchase — a
  `spotify_link_click` is a platform-observed click only (SPEC §12).
