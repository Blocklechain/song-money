# Phase 6 — cross-cutting seams (rootLevelNeeds)

Phase-6 backend foundation (contracts + `campaigns`/`analytics` API skeletons +
migration `0009`) is self-contained. The items below are the cross-folder seams
the lead's integration pass wires — documented here exactly like Phase 5's
award-hook seam. **The foundation agent did NOT edit any of the flows named
below.** Each is an explicit `rootLevelNeed`.

## 1. Analytics `emit()` call sites (SPEC §12)

The thin helper to call is
`services/api/src/modules/analytics/emit.ts::emitAnalyticsEvent(input, actingUserId)`
(fire-and-forget, server-stamped, never throws). It is imported into the owning
flow; that flow passes the canonical `AnalyticsEventKind` + the subject ids it
already holds. Nothing is emitted from a client as a total.

| Event kind | Emit from (existing flow — NOT edited by foundation) | Subject ids available |
|---|---|---|
| `impression` | `catalog` `GET /` list (`modules/catalog/routes.ts` → service browse), per card returned | `song_id`, `artist_id` |
| `page_view` | `catalog` `GET /:id` (song page) and the new `campaigns` `GET /:id` (campaign page) | `song_id` / `campaign_id`, `artist_id` |
| `song_preview` | `catalog` `GET /:id/preview` | `song_id`, `artist_id` |
| `unlock` | `unlocks` `POST /` after a SUCCESSFUL unlock (free or token) | `song_id`, `artist_id`, `campaign_id` if a free-unlock campaign covered it |
| `play_start` | `sessions` `POST /` (ranked session created) | `song_id`, `artist_id` |
| `play_complete` | `scores` `POST /` on an ACCEPTED submission (alongside the existing progression award hook) | `song_id`, `artist_id` |
| `repeat_play` | `scores` `POST /` when the player has a prior accepted play of the same song (server detects) | `song_id`, `artist_id` |
| `profile_view` | artist profile read (in-game artist page) | `artist_id` |
| `campaign_participation` | the campaign-goal progression hook (see §3) when a player joins/advances a goal | `campaign_id`, `artist_id` |

### Link clicks — `spotify_link_click` / `soundcloud_link_click`
There is **no server link-click endpoint** (`external-links` only has `/validate`).
These are genuinely client-originated, so the game/portal records them via the
**already-live beacon** `POST /analytics/events` with
`{ kind: "spotify_link_click" | "soundcloud_link_click", artist_id, song_id? }`.
No existing flow needs editing for these — this is a client wiring note.

**Batch beacon (added by analytics-api):** a client that accumulates a burst of
client-originated events (e.g. a results screen, a card-impression viewport flush)
posts them in one call to `POST /analytics/events/batch` `{ events: [...] }` (≤500).
The server de-duplicates identical events in the batch and stamps the acting user +
time; the body still never carries a count. Same server-authority contract as the
single beacon — this is a client wiring note, no server flow needs editing.

## 2. Campaign auto-activate / expire (SPEC §11)

No cron. The effective status is a pure function of the stored lifecycle + window
+ the **server** clock: `campaignStatusFromServerTime` in `@songmoney/contracts`,
used by `campaigns/rules.ts::effectiveStatus`. Every campaign READ derives the
live status on the fly, so correctness never depends on a sweep.

To keep the STORED `campaigns.status` column (which `catalog`/`admin`
`where status = 'active'` filters read) in step, `0009` ships
`sweep_campaign_statuses(now)` (SECURITY DEFINER, service-role). **rootLevelNeed:**
the lead invokes `campaigns/service.ts::sweepCampaignStatuses()` either lazily
(e.g. piggy-backed on the campaigns list read) or from a light scheduled trigger.
`draft` / `archived` are terminal and never swept.

## 3. Featured placement (SPEC §11 — admin-curated)

Artists only **request** featuring (`campaigns` `POST /:id/featured-request`, or
inline via `AdvancedCampaignInput.request_featured`). Approving a request — the
only thing that flips `campaigns.featured` true — belongs in the **admin** module
(service-role), not `campaigns`. **rootLevelNeed:** add an admin endpoint that
decides a `featured_placement_requests` row (`FeaturedPlacementDecisionInput`) and,
on approve, sets `campaigns.featured = true`.

## 4. Campaign-goal participation hook (SPEC §11)

`campaign_participation` is advanced by accepted gameplay, exactly like the
Phase-5 progression award hook. **rootLevelNeed:** the scores/progression accepted-
submission path should also evaluate active campaign goals for the played song and
upsert `campaign_participation` (server-authoritative; cosmetic/noncompetitive
rewards only), then `emitAnalyticsEvent({ kind: "campaign_participation", ... })`.
The goal-evaluation rules belong in a future `campaigns/goal-rules.ts` (pure),
mirrored from the challenges pattern.

## 5. Async analytics aggregation (SPEC §20)

`0009` ships `aggregate_analytics(day)` (SECURITY DEFINER). **rootLevelNeed:** a
light scheduled trigger (or lazy daily call) invokes
`analytics/service.ts::aggregateDay(day)`. Reads fall back to on-the-fly counts
when a day has no aggregates, so this is an optimization, not a correctness
dependency.

## 6. Portal app (`apps/artist-portal`)

Not owned by this agent. It is a Next.js 15 read/write surface matching
`apps/leaderboards` conventions (same Next version, a `home.smoke.test.tsx` render
test). It consumes the campaigns + analytics DTOs exported from
`@songmoney/contracts`. **rootLevelNeed:** scaffold it in the portal-agent's pass.

## 7. Campaigns-API build pass — new cross-folder seams (SPEC §11)

The campaigns-api build agent wired the write path (`publish_campaign` /
`sweep_campaign_statuses` RPCs), the ownership+rights guard, campaign-scoped
leaderboards, and free-unlock enforcement inside
`services/api/src/modules/campaigns`. Three seams reach into other folders:

- **Free-unlock in the unlocks path.** `unlocks/service.ts::unlockSong` should call
  `campaigns/free-unlock.ts::resolveFreeUnlock(songId)` (server clock) BEFORE charging a
  token; when it returns `eligible`, record the unlock with `source = 'free_campaign'`
  and skip the debit. The `player_song_unlocks.source` CHECK and the `UnlockSource`
  contract already allow `free_campaign`, so no schema/contract change is needed.
- **Efficient campaign leaderboard (leaderboards module).** `campaigns/leaderboard.ts`
  reuses the leaderboards module's own `getLeaderboard` per campaign song (scoring +
  moderation visibility unforked). A single-query `leaderboard_entries WHERE song_id IN
  (...)` method on `LeaderboardStore`, injected through `CampaignLeaderboardDeps`, would
  be cheaper at large tracklists. Optimization only — correctness holds today.
- **Status sweep trigger.** Invoke `campaigns/service.ts::sweepCampaignStatuses()` lazily
  or from a light scheduled trigger to keep the stored `campaigns.status` column in step
  (reads already derive live status — see §2).

The economy consumes NO new campaign token: a campaign can only list songs the artist
owns and has published, so the publish entitlement is honored transitively (each song
already cost an upload token + passed rights attestation). No ledger logic is duplicated.
