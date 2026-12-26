# app/campaigns/ — Campaign management

**Owner: `campaigns` build agent.** Built on the Phase-6 portal scaffold (shared
layout / auth / API client / UI primitives) — none of which is edited here.

The primary promotion tool (SPEC §11): Quick Campaign Maker and Advanced
Console, tracklist ordering, start/end scheduling, visualizer defaults + per-song
overrides, free-unlock windows, goals, and the campaign leaderboard read view.

Campaigns **auto-activate and expire by server time** — the client only renders
server-computed state (`effective_status` / `server_time`); it never derives
active/expired itself (SPEC §16). Featured placement is admin-curated, not
auto-granted. All talk to the campaigns-api goes through the contracts DTOs in
`@songmoney/contracts` and the shared `@/components/ui` primitives.

## Routes

| Route | Screen |
|---|---|
| `/campaigns` | List of the artist's campaigns with server-derived status chips |
| `/campaigns/new` | **Quick Campaign Maker** — fast guided publish flow |
| `/campaigns/advanced` | **Advanced Console** — full editor |
| `/campaigns/[id]` | Campaign read view + schedule / archive / featured-request |

## Internals (`_components/`)

A Next.js private folder (not a route). `gateway.ts` is the single typed seam
over `services/api` (every response validated against a contracts Zod schema);
`useGateway(override?)` binds it to the session — the `override` is the render-
test seam (mirrors `lib/session.tsx`'s `initialSession`), production always uses
the real `httpGateway`. `format.ts` holds the pure, framework-free helpers
(status labels, window validation mirroring `campaigns/rules.ts`, the pre-publish
cost summary) tested in `format.test.ts`.

## rootLevelNeeds (see `docs/PORTAL_CAMPAIGNS.md`)

1. The campaigns-api **publish/schedule RPC seam** (`campaigns/service.ts`
   `createQuickCampaign` / `createAdvancedCampaign` / `updateCampaignSchedule`
   currently throw "wired by the campaigns-api build agent"). The portal calls
   them correctly; they succeed once that seam lands.
2. **`GET /campaigns/:id/leaderboard`** — the campaign leaderboard endpoint is
   not yet mounted (see `docs/CAMPAIGNS_CLIENT.md`). The read view states this
   plainly rather than faking a call; wire the endpoint + render rankings here.
3. Promote `ListSongsResponse` / `SongSummary` into `@songmoney/contracts` (they
   live in `services/api/src/modules/songs/dto.ts`); `_components/gateway.ts`
   parses a local subset until then.
