# `reports` module (Phase-7 FOUNDATION skeleton)

User-facing content reporting (SPEC §15), mounted at `/reports`. Adds `user`
report targets on top of the Phase-1 `/moderation/reports` endpoint.

| Method | Path | Auth | Purpose |
|---|---|---|---|
| POST | `/reports` | required | file a report (`song`/`campaign`/`artist`/`user`) |
| GET | `/reports/mine` | required | the caller's own reports |

Shapes come from `@songmoney/contracts`: `CreateReportInput`, `ReportKind`,
`ReportReason`, `ReportStatus`, `CreateReportResponse`.

## Status: IMPLEMENTED (Phase-7)

`service.ts` + `store.ts` are wired to Supabase, mirroring
`modules/moderation/store.ts` and using migration `0010`'s `reports.target_type`
extension (adds `user`). The reporter is always the authenticated principal
(never the body); a report enters the shared `public.reports` moderation queue;
open reports dedupe by `(reporter, target, reason)`; reports against a
non-existent target are 404; self-reports (`user` kind) are rejected. Players
can only FILE reports here — ADMIN review + enforcement lives behind `/admin`
(authority boundary, SPEC §14/§15). Covered by `service.test.ts`.

## Admin review → enforcement

`ReportDecision` (contracts) is the contract between this queue and enforcement.
The decide route lives in the `admin` module:
`POST /admin/reports/:id/decide` → `svc.decideReport` → the atomic
`moderation_takedown(...)` RPC (migration 0010) for song/campaign
unpublish/remove/restore + report flip + immutable audit, or an
artist-suspension / user-block + audit. See `docs/MODERATION_PHASE7.md`.

## rootLevelNeeds (for the lead's integration pass)

- **Consolidation with `/moderation/reports`.** The Phase-1 `moderation` module
  still exposes `POST /moderation/reports` for `song`/`artist`/`campaign`. This
  module is the broader surface (adds `user`). Both are kept for now; the lead
  decides whether to redirect the old one here or keep both (PHASE7 note #5).
