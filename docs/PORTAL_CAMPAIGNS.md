# Portal campaigns (apps/artist-portal) — build notes & rootLevelNeeds

Phase-6 **PORTAL CAMPAIGNS** (SPEC §11). The Quick Campaign Maker, the Advanced
Console, the artist's campaign list with server-derived status chips, and the
campaign read view + lifecycle controls. Built on the portal scaffold; imports
all shapes from `@songmoney/contracts`; reuses the shared layout / session /
API client / `@/components/ui` primitives without editing them.

## What landed (all inside `apps/artist-portal/src/app/campaigns/`)

- Routes: `page.tsx` (list), `new/page.tsx` (quick maker), `advanced/page.tsx`
  (advanced console), `[id]/page.tsx` (detail).
- `_components/` (a Next private folder, not a route): `gateway.ts` (+`useGateway`),
  `format.ts`, `StatusChip`, `SongPicker`, `VisualizerPicker` + `VisualizerPreview`,
  `ArtworkField`, `CampaignLeaderboardPanel`, `QuickCampaignMaker`,
  `AdvancedCampaignConsole`, `CampaignsList`, `CampaignDetailView`,
  `campaigns.module.css`, and tests.

Server-is-authority (SPEC §16): the client only submits a draft/publish intent
and reflects `effective_status` / `server_time`; it never computes campaign
state, `featured`, participation totals, or leaderboard rankings. Window
validation client-side mirrors `campaigns/rules.ts::assertWindowValid` to fail
fast — the server re-checks. The song picker only offers owned+published songs
(matching `assertSongsOwnedAndPublished`). No Spotify/SoundCloud, no crypto.

## Verify

```
cd /Volumes/ExtremePro/songmoney-rhythm
npm run build                                   # all workspaces — succeeded; portal routes compiled & typechecked
npm run typecheck --workspace @songmoney/artist-portal   # clean
npm run test --workspace @songmoney/artist-portal        # 50 passed (8 files); campaigns: 15 tests across 4 files
```

## rootLevelNeeds (cross-folder seams for the lead's integration pass)

1. **Campaigns-api publish/schedule RPC seam.** `services/api/src/modules/
   campaigns/service.ts` `createQuickCampaign`, `createAdvancedCampaign` and
   `updateCampaignSchedule` currently `throw AppError.internal("… wired by the
   campaigns-api build agent …")`. The portal already POSTs/PATCHes the correct
   contract inputs (`QuickCampaignInput` / `AdvancedCampaignInput` /
   `UpdateCampaignScheduleInput`) and renders `CampaignPublishResult`; publishing
   works end-to-end the moment that seam persists via the `0009` RPCs. Until then
   the UI surfaces the server error honestly (no fake success).

2. **`GET /campaigns/:id/leaderboard`.** The campaign-specific leaderboard read
   endpoint is not mounted on `services/api` (confirmed in `routes.ts`;
   `LeaderboardScope` has no `campaign` value). `docs/CAMPAIGNS_CLIENT.md` lists
   the same need for the Godot client. `CampaignLeaderboardPanel` states plainly
   that rankings populate from server-validated gameplay once the endpoint lands,
   rather than faking a call to a route that does not exist. Wire the endpoint
   (+ a `CampaignLeaderboardResponse` contract) and the panel can render rows.

3. **Promote `ListSongsResponse` / `SongSummary` to `@songmoney/contracts`.**
   They live in `services/api/src/modules/songs/dto.ts` (the module's own note
   already flags this). `_components/gateway.ts` parses a forgiving local subset
   (`PortalSong`) of `GET /songs` until they are exported; swap to the import then.

4. **Artist-profile links on the campaign page.** `AdvancedCampaignInput` has no
   profile-links field; the artist's public discovery links come from the artist
   profile (owned by the auth/upload surface) and render on the in-game campaign
   page. No portal field is needed — noted so the integration pass knows the
   console intentionally does not duplicate link management.

5. **Artwork asset confirmation.** `ArtworkField` uses the real presign →
   direct-to-R2 PUT flow (`POST /uploads/presign`, kind `artwork`) and reports
   the `cover_asset_id`. If the campaign publish path requires an explicit
   "asset uploaded/confirmed" step for campaign covers (songs have an `uploaded`
   flag), the uploads/campaigns-api seam should confirm it; the cover is optional
   so this never blocks publishing.
