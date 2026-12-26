# song.money Rhythm — API Reference

The backend is a **Hono** REST API (`services/api`), module-per-folder and
auto-mounted (see `services/api/src/modules/README.md`). Every request/response
shape comes from `@songmoney/contracts`; errors use the standard envelope
(`ApiErrorResponse`): `{ "error": { "code", "message", "details" } }`.

- **Auth:** `Authorization: Bearer <supabase-jwt>` unless noted. `optional`
  means the endpoint works anonymously but personalizes for a valid token.
- **Base units:** token balances/amounts are integer token counts. Prices are
  USD cents.
- **Pagination:** cursor-based — `?limit=&cursor=`; responses carry
  `{ items, nextCursor }` (`nextCursor: null` at the end).

---

## Phase 1 — Backbone (existing)

| Method | Path | Auth | Purpose |
|---|---|---|---|
| POST | `/auth/signup` | — | Create account; requires `accept_terms: true` (records current Terms+Privacy acceptance); free signup grants (SPEC §10); IP rate-limited |
| POST | `/auth/signin` | — | Sign in (username or email); IP rate-limited |
| POST | `/auth/signout` | bearer | Revoke session |
| GET | `/auth/me` | bearer | Current user |
| DELETE | `/auth/me` | — | **410 Gone** — retired; use `POST /account/deletion` (grace-period anonymize-in-place) |
| POST | `/auth/recover`, `/auth/verify-email/resend` | — | Recovery / resend verification |
| POST/GET/DELETE | `/auth/passkeys/*` | mixed | WebAuthn ceremonies |
| POST/PATCH/GET | `/artist/profile` | bearer | Artist profile (artist capability) |
| POST | `/uploads/presign` | bearer | Presigned R2 upload (master/artwork) |
| POST | `/songs` | bearer (artist) | Create a song from an uploaded master (reserves an upload token) |
| POST | `/songs/bulk` | bearer (artist) | Bulk / super-upload (same pipeline) |
| GET | `/songs`, `/songs/:id` | bearer (artist) | The artist's own songs |
| POST | `/songs/:id/external-links` | bearer (artist) | Replace a song's public links |
| GET/POST | `/processing/*` | bearer (artist) | Job status / retry |
| POST | `/external-links/validate` | bearer | Validate a public Spotify/SoundCloud link |
| POST | `/moderation/reports`, `/moderation/takedowns` | mixed | UGC moderation |

---

## Phase 3 — Catalog & Economy (new)

### Catalog (`/catalog`) — SPEC §8

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| GET | `/catalog` | optional | `CatalogQuery` (query string) → `CatalogListResponse` (page of `CatalogSong`) |
| GET | `/catalog/:id` | optional | → `CatalogSongDetail` |
| GET | `/catalog/:id/preview` | — | → `SongPreviewResponse` |

`CatalogQuery`: `q`, `genre`, `difficulty`, `artist_id`, `campaign_id`,
`free_to_unlock`, `unlocked`, `sort` (`trending`|`newest`|`most_played`|
`popularity`|`title`|`artist`, default `trending`), `limit` (≤50), `cursor`.
Only published, non-suspended songs are returned; `unlock` reflects the caller.

### Wallet (`/wallet`) — SPEC §10

| Method | Path | Auth | Response |
|---|---|---|---|
| GET | `/wallet` | bearer | `WalletResponse` — `upload`/`unlock` `WalletBalance` (free vs purchased vs total) + `entitlements` |

### Unlocks (`/unlocks`) — SPEC §10

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| POST | `/unlocks` | bearer | `UnlockRequest` `{ song_id }` → `UnlockResponse` |

`201` on a fresh unlock (1 token spent), `200` on an idempotent replay
(`already_unlocked: true`, no charge). Unlocks are permanent.

### Store & IAP (`/iap`) — SPEC §10

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| GET | `/iap/products` | — | → `StoreCatalogResponse` (`StoreProduct[]`) |
| POST | `/iap/validate` | bearer | `IapValidateRequest` → `IapValidateResponse` |

`IapValidateRequest` carries `product_id`, `transaction_id`, and either
`signed_transaction` (StoreKit 2 JWS, preferred) or `receipt_data` (legacy).
Verification is **server-side**; `result` ∈ `granted`|`duplicate`|`invalid`|
`refunded`|`revoked`. Grants are deduped by Apple `transaction_id`. Local/dev:
send a `DEV-SANDBOX.<base64url>` receipt (dev verifier only, never production).

### Entitlements & publish (`/entitlements`) — SPEC §10

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| GET | `/entitlements` | bearer | → `{ entitlements: SuperUploadEntitlement[] }` |
| GET | `/entitlements/publish-eligibility/:songId` | bearer (artist) | → `PublishEligibility` |
| POST | `/entitlements/publish` | bearer (artist) | `PublishRequest` `{ song_id }` → `PublishResult` |

Publishing a `ready` song consumes **one upload token** (once per song); a failed
song never reaches publish. See `docs/ECONOMY.md`.

---

## Phase 4 — Leaderboards & Competitive Integrity (new)

The leaderboard score is the **server-recomputed** score (SPEC §16); the client
score is never trusted. See `docs/LEADERBOARDS.md` for the recompute, binding,
dedupe, anti-abuse and moderation-visibility rules, and `docs/SCORING.md` for the
canonical scoring model.

### Sessions (`/sessions`) — SPEC §16

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| POST | `/sessions` | bearer | `RankedSessionStart` `{ song_id, difficulty, chart_version }` → `RankedSession` |
| GET | `/sessions/:id` | bearer | → `RankedSession` (owner-only) |

Opens a session pinned to the **current published chart** for the
`(song, difficulty)`. A stale `chart_version` is rejected `409 conflict`. The
response echoes the pinned chart's `content_hash`/`note_count`/`max_score`.

### Scores (`/scores`) — SPEC §16

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| POST | `/scores` | bearer | `ScoreSubmission` `{ session_id, input_events, client_reported }` → `SubmissionResult` |
| GET | `/scores/:id/share` | — | → `ShareableResult` (accepted + published only; flagged → 404) |

`input_events` is the compact tap log (`InputEvent` = `{ lane, t_ms }`). The
server loads the pinned chart, **recomputes** the authoritative score, and
returns `outcome` (`accepted`|`flagged`), the score/accuracy/grade/combo,
`suspicious_reasons[]`, and `rank`. One submission per session (idempotent dedupe).

### Leaderboards (`/leaderboards`) — SPEC §16, §21 Phase 4

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| GET | `/leaderboards` | — | `LeaderboardQuery` (query string) → `LeaderboardResponse` |
| GET | `/leaderboards/players/:handle` | — | → `PlayerProfile` |
| POST | `/leaderboards/moderation` | bearer (admin) | `LeaderboardModerationRequest` → `LeaderboardModerationResult` |

`LeaderboardQuery`: `scope` (`global`|`song`|`difficulty`), `song_id`
(required for song/difficulty), `difficulty` (required for difficulty),
`chart_version` (optional pin), `limit` (≤100), `cursor`, `around_user`. Only
**accepted, non-flagged** entries appear. The public read endpoints power the
read-only leaderboard website (SPEC §2C).

## Phase 6 — Campaigns & Analytics (new)

### Campaigns (`/campaigns`) — SPEC §11

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| GET | `/campaigns` | optional | query `limit` (≤100), `cursor` → `CampaignListResponse` (public discovery) |
| GET | `/campaigns/:id` | optional | → `CampaignDetail` (tracklist, goals, effective status) |
| GET | `/campaigns/:id/leaderboard` | optional | query `limit`, `cursor` → `LeaderboardResponse` (campaign-scoped) |
| GET | `/campaigns/mine` | bearer (artist) | query `limit`, `cursor` → `CampaignListResponse` (any lifecycle) |
| POST | `/campaigns/quick` | bearer (artist) | `QuickCampaignInput` → `CampaignPublishResult` |
| POST | `/campaigns/advanced` | bearer (artist) | `AdvancedCampaignInput` → `CampaignPublishResult` |
| PATCH | `/campaigns/:id/schedule` | bearer (artist, owner) | `UpdateCampaignScheduleInput` → `CampaignPublishResult` |
| POST | `/campaigns/:id/featured-request` | bearer (artist, owner) | `FeaturedPlacementRequestInput` → `FeaturedPlacementRequest` |

**Server is the sole authority for state.** `effective_status`
(`draft`/`scheduled`/`active`/`expired`/`archived`) is DERIVED from the server
clock on every read (`campaignStatusFromServerTime`), so a future-start campaign
never leaks into public discovery and an expired one is read-only — correctness
never depends on the status sweep (which only keeps the stored column warm).
Free-unlock windows let flagged tracks unlock without a token during the window.
Featured placement is **admin-curated**: artists only *request* it (see admin).

### Analytics (`/analytics`) — SPEC §12

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| POST | `/analytics/events` | optional | `AnalyticsEventInput` `{ kind, song_id?, campaign_id?, artist_id?, props? }` → `RecordAnalyticsEventResponse` |
| POST | `/analytics/events/batch` | optional | `{ events: AnalyticsEventInput[] }` (≤500) → `{ recorded, deduped, occurred_at }` |
| GET | `/analytics/summary` | bearer (artist, owner) | query `scope`,`scope_id`,`from`,`to`,`granularity` → `AnalyticsSummaryResponse` |
| GET | `/analytics/timeseries` | bearer (artist, owner) | + `metrics=a,b,…` → `AnalyticsTimeSeriesResponse` |
| GET | `/analytics/songs` | bearer (artist, owner) | query `scope`,`scope_id`,`from`,`to` → `SongAnalyticsBreakdownResponse` |
| GET | `/analytics/campaigns` | bearer (artist, owner) | query `scope`,`scope_id`,`from`,`to` → `CampaignAnalyticsBreakdownResponse` |

Events are **server-recorded facts** (the server stamps `occurred_at` + the
acting user; a body never carries a count). The ingest is emitted both from the
client beacon (Spotify/SoundCloud link clicks only — SPEC §13, no credentials)
and server-side from the owning flows (`impression`/`page_view`/`song_preview`
from catalog, `unlock` from unlocks, `play_start` from sessions, `play_complete`
+ `repeat_play` from scores, `campaign_participation` from the campaign-goal
hook). Reads are **owner-scoped** and privacy-aggregated (counts only, never
per-user rows). Summary/timeseries counts are correct even before the async
roll-up runs: they fall back to on-the-fly folding of the raw stream (the roll-up
is a performance optimization, not a correctness dependency — SPEC §20).

### Admin — featured placement (`/admin`) — SPEC §11, §15

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| POST | `/admin/featured-requests/decide` | bearer (admin) | `FeaturedPlacementDecisionInput` `{ request_id, approve, decision_note? }` → `{ request, campaign, action }` |

Approving is the ONLY path that sets `campaigns.featured = true`; it is
service-role only, so an artist can never self-grant featuring.

---

## Phase 7 — Moderation, Account/Privacy & Observability (new)

### Content reporting (`/reports`) — SPEC §15

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| POST | `/reports` | bearer | `CreateReportInput` `{ target_type: song\|campaign\|artist\|user, target_id, reason, details? }` → `CreateReportResponse`; reporter asserted server-side, open reports dedupe, self-report rejected; **rate-limited** per user |
| GET | `/reports/mine` | bearer | → the caller's own reports |

A reporter can only FILE; admins DECIDE (authority boundary). Reports enter the
shared `public.reports` queue reviewed under `/admin/*`.

### Account lifecycle & privacy (`/account`) — SPEC §14, §15

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| POST | `/account/deletion` | bearer | `CreateAccountDeletionInput` `{ confirm_username, reason? }` → `AccountDeletionResponse` (opens grace period; the SINGLE deletion path) |
| GET | `/account/deletion` | bearer | → current/latest `AccountDeletionResponse` |
| DELETE | `/account/deletion` | bearer | cancel a deletion within the grace window |
| POST | `/account/export` | bearer | `CreateDataExportInput` → `DataExportResponse` (download-my-data bundle, signed URL) |
| GET | `/account/export` | bearer | → the caller's export requests |
| GET | `/account/terms` | bearer | → `TermsStatusResponse` (per-policy current vs accepted) |
| POST | `/account/terms` | bearer | `AcceptTermsInput` `{ acceptances: [{ kind, version }] }` → `TermsStatusResponse` |
| GET | `/account/consent` | bearer | → `{ items: PrivacyConsent[] }` |
| PUT | `/account/consent` | bearer | `SetConsentInput` `{ consent_kind, granted }` → `PrivacyConsent` |

Deletion is **anonymize-in-place** (a tombstone): the grace-period request is
filed here and the irreversible `purge_account` RPC runs out-of-band once
`grace_until` elapses — it erases PII (incl. rights-attestation `ip_address`/
`user_agent`), de-links behavioral analytics (`analytics_events.user_id` → null),
and deletes personal gameplay data while RETAINING the append-only token ledger,
purchases, moderation history and terms-acceptance proof. **Terms gate:** upload
(`POST /songs`, `/songs/bulk`) is blocked until the artist has accepted the
current Terms+Privacy versions, re-gating on a version bump.

### Admin moderation decisions (`/admin`) — SPEC §15, §18

| Method | Path | Auth | Request → Response |
|---|---|---|---|
| POST | `/admin/reports/:id/decide` | bearer (admin) | `ReportDecision` `{ status, action?, notes? }` → `{ report, enforcement?, action? }`; `actioned` + a song/campaign verb runs the atomic `moderation_takedown` RPC (state change + immutable audit + report flip in ONE transaction) |
| POST | `/admin/reports/:id/review` | bearer (admin) | `ReviewReportRequest` → `{ report, action? }` |
| POST | `/admin/takedowns/:id/decide` | bearer (admin) | `TakedownDecisionRequest` `{ status }` → `{ takedown, enforcement? }`; `actioned` atomically unpublishes the infringing song via the RPC |
| POST | `/admin/campaigns/:id/unpublish` · `/restore` | bearer (admin) | moderation takedown of a campaign (`campaigns.moderation_hidden` via the atomic RPC) |

A moderation-hidden campaign (and a reported-and-actioned song) disappears from
ALL non-admin reads (public discovery, detail, campaign leaderboard, the catalog
free-unlock join). The whole `/admin` module is service-role only.

### Health & observability (`/health`) — SPEC §20, §21

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/health` | — | Legacy bare probe |
| GET | `/health/live` | — | Liveness (process + event loop); DB-free |
| GET | `/health/ready` | — | Readiness; 200 ready / **503** when a critical dep (Postgres) is unreachable |
| GET | `/health/metrics` | `METRICS_TOKEN` (prod) | In-process metrics snapshot (JSON or `?format=prometheus`). The per-request metrics middleware is wired in the bootstrap, so this reflects real traffic (`http_requests_total`, `http_request_duration_ms`, `rate_limited_total{surface}`). |

### Abuse rate limiting (SPEC §19)

The durable Postgres fixed-window limiter (shared with the ranked pipeline) now
also guards: `POST /auth/signup` + the login surfaces (`/auth/signin`,
`/auth/passkeys/authenticate/verify`) **keyed by client IP**; and `POST /unlocks`,
`POST /uploads/presign`, `POST /songs`(+`/bulk`), `POST /reports` **keyed by
user**. Over-limit → **429** `rate_limited` with a `Retry-After` header. Caps +
windows are env config (defaults: signup 10/10 min, login 20/5 min, unlocks
60/min, uploads 30/10 min, reports 20/10 min).

---

## Error codes

`bad_request` (400) · `unauthorized` (401) · `forbidden` (403) · `not_found`
(404) · `conflict` (409) · `validation_failed` (422) · `unprocessable` (422,
e.g. insufficient tokens) · `rate_limited` (429) · `internal` (500).
