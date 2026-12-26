# Moderation / Reporting / Takedown (Phase-7, SPEC §15 / §18)

Server-authoritative moderation built on the migration-0010 foundation. Owner of
this slice: the moderation build agent. Folders: `services/api/src/modules/reports`
(filled), and the `moderation` + `admin` modules (extended). No other agent's
scaffold was edited.

## What this slice implements

- **Content reporting** (`/reports`, any authenticated user) over the broader
  `ReportKind` — `song` / `campaign` / `artist` / `user`. Reporter asserted
  server-side; open reports dedupe; non-existent targets 404; self-report
  rejected. Enters the shared `public.reports` queue. (`modules/reports`.)
- **Moderation queue + review** (`/admin/*`, admin/service-role only). Existing
  review/enforcement plus the NEW atomic enforcement path:
  - `POST /admin/reports/:id/decide` (`ReportDecision`) — the one-step
    report → enforcement entry. `actioned` + a song/campaign verb drives the
    atomic `moderation_takedown` RPC (state change + immutable
    `moderation_actions` audit + report status flip, one transaction);
    `suspend_artist` / `block_user` flip the report + append an audit row;
    `dismissed` closes with a `dismiss_report` audit. The enforcement verb must
    match the report's target type, else `bad_request`. A terminal report cannot
    be re-decided (`conflict`).
  - `POST /admin/campaigns/:id/unpublish` + `/restore` — campaign takedown via
    `campaigns.moderation_hidden` (atomic RPC + audit).
- **Copyright / DMCA takedown.** `POST /admin/takedowns/:id/decide` now, on
  `actioned`, atomically **unpublishes the infringing song** via the RPC and
  marks the request `actioned`; `dismissed` moves nothing.
- **Account suspension.** `suspend_artist` / `restore` (existing) + the
  report-driven `suspend_artist` path.
- **User blocking honored in reads.** `modules/moderation/blocking.ts` exposes
  pure, reusable helpers: `blockedUserIds(store, viewerId, {mutual})` and
  `hideBlocked(items, ids, getUserId)`, backed by new store reads
  `listBlockedByUser` (one-directional, catalog/artist) and `listBlockRelations`
  (both directions, social/leaderboard).

## §18 state-machine tie-in

The forward path (`moderation eligibility → ready → published`) is the
processing/entitlements subsystem. This slice owns the **reverse path**:
`published → unpublished | removed` (song) and `visible → moderation_hidden`
(campaign), plus the safe `restore` back to `published` / visible — all via the
atomic `moderation_takedown` RPC so state and audit never diverge.

## rootLevelNeeds (for the lead's integration pass)

1. **Block-honoring in catalog reads (owner: catalog agent).** Import
   `blockedUserIds` + `hideBlocked` from `modules/moderation/blocking.js` and
   apply them in `modules/catalog/store.ts` after the published/not-suspended
   gate. Mapping needed: a song's author id is `artist_profiles.user_id` for the
   song's `artist_id` — filter the viewer's one-directional blocklist on that.
   The helper is pure + tested here; the catalog read is not edited by this slice.
2. **Block-honoring in leaderboard / social reads (owner: leaderboards agent).**
   Same helpers with `{ mutual: true }` so a block hides both parties' entries.
3. **Campaign public reads must add `AND moderation_hidden = false`
   (owner: campaigns/catalog agent).** This slice sets the flag; the read-side
   filter is theirs (also PHASE7 note #6).
4. **Analytics `emit()` for moderation events (owner: analytics/lead).** Report
   filing and takedown/suspension decisions are candidates for analytics events
   (e.g. `report_filed`, `content_taken_down`). Not wired here to avoid editing
   the `analytics` module; add an `emit(...)` call at the decide/enforce points
   if the product wants moderation metrics.
5. **Appeals (owner: lead, needs new structure).** SPEC says players/artists can
   `report/appeal`. Report intake is the reporting half. A dedicated appeal flow
   (artist contests a suspension/takedown) needs a new table + RPC, i.e. a
   migration beyond `0010`; deferred so this slice adds no structure outside
   `0010`.
6. **Direct admin song routes still two-statement.** `setSongRemoval` /
   `restoreSong` (the manual console actions) remain state-then-audit. The atomic
   RPC path is now available (`takedownContent`); the lead may migrate those
   routes to it (PHASE7 note #4). Left intact here to avoid changing a working,
   tested surface another phase owns.
7. **`/reports` vs `/moderation/reports` consolidation (owner: lead).** Both are
   kept; `/reports` adds the `user` target (PHASE7 note #5).
