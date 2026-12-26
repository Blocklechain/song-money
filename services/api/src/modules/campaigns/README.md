# `campaigns` module (SPEC §11) — Phase-6 foundation

Artist campaign platform. Mounted at `/campaigns` by the folder auto-loader.

## What is DONE (foundation)
- **Contracts** (`@songmoney/contracts`): `Campaign`, `CampaignSong`, `CampaignGoal`,
  `CampaignParticipation`, `CampaignStatus` (`draft|scheduled|active|expired|archived`),
  `FeaturedPlacementRequest`, `QuickCampaignInput`, `AdvancedCampaignInput`,
  `CampaignDetail`/`CampaignSummary`/`CampaignListResponse`/`CampaignPublishResult`, and the
  pure, client-mirrored helpers `campaignStatusFromServerTime`, `isCampaignPublic`,
  `isFreeUnlockOpen`.
- **Reads (live, server-authoritative):** `GET /` (public active/expired),
  `GET /mine` (owner), `GET /:id` (owner sees non-public lifecycles). The effective status
  is derived from the SERVER clock on every read (`rules.effectiveStatus`), never trusted
  from a client.
- **Pure rules** (`rules.ts`): status derivation, tracklist + schedule-window validation.
- **Migration 0009:** `archived` status, `campaigns.free_unlock_*` window columns,
  `campaign_songs.visualizer_override`, `featured_placement_requests` table, and the atomic
  SECURITY DEFINER RPCs `publish_campaign`, `sweep_campaign_statuses`.

## What the campaigns-api BUILD AGENT wired (DONE)
- **`store.publishCampaign`** → calls the atomic `publish_campaign` RPC (0009): one
  transaction creates/updates the campaign and REPLACES its tracklist + goals. An
  unapplied migration surfaces a clear PGRST202 message; the RPC's ownership miss
  (`not found for artist`) maps to a 404.
- **`store.sweepStatuses`** → calls `sweep_campaign_statuses(now)`; exposed via
  `service.sweepCampaignStatuses()` for the lead's lazy/scheduled trigger (reads already
  derive live status — SPEC §11 "no cron needed"). *(rootLevelNeed #2 below.)*
- **`store.requestFeatured`** → inserts a pending `featured_placement_requests` row
  (service-role; admin decides — approval lives in the admin module).
- **`store.ownedPublishedSongIds`** → the ownership + rights guard: the subset of
  requested songs the caller OWNS and has PUBLISHED.
- **`store.freeUnlockCandidatesForSong`** → the campaigns that flag a song free-unlock,
  with their window — backs `free-unlock.ts`.
- **`service.createQuickCampaign` / `createAdvancedCampaign` / `updateCampaignSchedule`** →
  validate window + ordered tracklist + song ownership/rights, map to `publishCampaign`,
  return `CampaignPublishResult`. The schedule patch PRESERVES the tracklist/goals (re-supplied
  to the replace-everything RPC) and enforces archive terminality (archived = read-only).
- **`GET /campaigns/:id/leaderboard`** (`leaderboard.ts`) → campaign-scoped board that
  REUSES the Phase-4 leaderboards scoring (per-song `getLeaderboard` + the pure `rankPage`),
  a player's best across the tracklist. *(rootLevelNeed #1 below.)*
- **Free-unlock enforcement** (`free-unlock.ts`): `resolveFreeUnlock(songId, now)` /
  pure `isSongFreeUnlockable` decide whether a song unlocks for free right now. *(rootLevelNeed #3.)*
- **Pagination**: `GET /` and `GET /mine` page with an opaque offset cursor (`cursor.ts`,
  mirroring catalog/leaderboards).

## Economy / rights note
There is NO separate "campaign token" in the economy (SPEC §10 defines only `upload` +
`unlock`). A campaign is a promotional layer over ALREADY-PUBLISHED songs, so the publish
entitlement is honored transitively: `ownedPublishedSongIds` lets a campaign include only
songs the artist owns and has published — each of which consumed one upload token and
passed the mandatory rights attestation at upload (SPEC §19). The `publish_campaign` RPC
mints no ledger row (no duplicated ledger logic). If a dedicated per-campaign attestation
field is later wanted it is a **contracts** change (out of this folder's scope).

## rootLevelNeeds (cross-folder — lead integration pass)
1. **Efficient campaign-leaderboard seam (leaderboards module).** `leaderboard.ts` composes
   the leaderboards module's public `getLeaderboard` once per campaign song. For large
   tracklists a single-query `leaderboard_entries WHERE song_id IN (...)` store method on
   `LeaderboardStore` would be cheaper; inject it via `CampaignLeaderboardDeps`. Correctness
   does not depend on it (scoring + moderation visibility are reused as-is today).
2. **Status sweep trigger.** Invoke `campaigns/service.ts::sweepCampaignStatuses()` lazily
   or from a light scheduled trigger to keep the stored `campaigns.status` column in step
   (catalog/admin `where status='active'`). Reads already derive live status.
3. **Free-unlock in the unlocks path (unlocks module).** `unlocks/service.ts::unlockSong`
   should call `campaigns/free-unlock.ts::resolveFreeUnlock(songId)` BEFORE charging a
   token; when `eligible`, record the unlock with `source = 'free_campaign'` and skip the
   debit (the `player_song_unlocks.source` CHECK already allows `free_campaign`; `UnlockSource`
   already includes it). No contracts change needed.

## Hard rules honored
- SERVER IS THE SOLE AUTHORITY: no endpoint sets effective status, `featured`, or
  participation totals; `publish_mode` maps only to the STORED lifecycle (`draft`/`active`),
  and scheduled/active/expired are always derived from the server clock. Ownership is asserted
  in code (service-role bypasses RLS) before every write.
- `featured` flips only on admin approval (admin module) of a `featured_placement_requests`
  row. This module only lets an artist REQUEST it.
