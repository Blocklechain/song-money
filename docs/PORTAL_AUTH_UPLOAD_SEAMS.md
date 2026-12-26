# Artist Portal — auth/upload build agent: cross-folder seams (rootLevelNeeds)

The portal **auth + upload** surface (`apps/artist-portal/app/(auth)`, `app/upload`,
`app/songs`, `app/profile`, and `src/components/auth-upload/`) is built on the
Phase-6 scaffold (shared layout, session layer, API client, UI primitives). It
imports every shape it can from `@songmoney/contracts` and reuses the scaffold's
`useSession`/`useApi` + `@/components/ui`. The items below are the only things
that need work OUTSIDE this agent's folders — documented here like the Phase-5
award-hook seam so the lead's integration pass can wire them. **This agent did
not edit any file outside its folders.**

## 1. Promote portal-local DTOs into `@songmoney/contracts`
`src/components/auth-upload/contracts.ts` mirrors shapes that are **not yet
exported from contracts** (they live module-locally in the API):
- Passkey/account ceremonies — `WebAuthnOptionsResponse`, `PasskeySummary`,
  `PasskeyListResponse`, `PasskeyRegistrationVerifyResponse`, `AuthActionAck`,
  `AccountDeletionResponse` (currently `services/api/.../auth/dto.ts`).
- Artist song reads — `SongSummary`, `ListSongsResponse`, `SongDetail`,
  `SongDetailResponse` (currently `services/api/.../songs/dto.ts`).

Both the API's `auth/dto.ts` and `songs/dto.ts` already flag this. When contracts
is next edited, move these in and delete the portal mirror so client+API share
one definition (SPEC §17 — no drift). No behavior change; pure consolidation.

## 2. Song withdraw / unpublish endpoint (SPEC §13 song management)
The task asks for song **withdraw**, but the songs module exposes no
unpublish/withdraw endpoint (`SongStatus` has `unpublished`/`removed`, but
nothing transitions a `published` song there outside moderation takedown). The
Songs screen surfaces a **disabled** "Withdraw" control pointing at the
moderation takedown path. **Need:** an owner-scoped `POST /songs/:id/withdraw`
(or `PATCH /songs/:id` status→`unpublished`), service-role-guarded, idempotent.
Portal wiring is a one-liner once it exists.

## 3. Bulk per-item external links / metadata (SPEC §10 Super-Upload)
`BulkUploadItem` has no `external_links` (or metadata) field, so the bulk
endpoint can't attach pasted Spotify/SoundCloud links atomically. The
Super-Upload flow therefore attaches links **after** `POST /songs/bulk` via the
existing per-song `POST /songs/:id/external-links` (best-effort; never pulls
audio — SPEC §13). **Need (optional, cleaner):** add `external_links` to
`BulkUploadItem` so the batch attaches them in one shot, and/or a server-side
keyless oEmbed **metadata-extraction seam** to pre-fill titles (must fail safe
and never be required — SPEC §13).

## 4. Post-create song visualizer/palette edit (SPEC §7)
The visualizer + palette are set at upload (`CreateSongRequest.visualizer`) and
shown read-only in song detail. There is no endpoint to change them later.
**Need:** a `PATCH /songs/:id` (owner-scoped) accepting a `VisualizerConfig` so
the Songs screen can edit mode/intensity/palette after upload. Not blocking.

## 5. Username-availability probe (SPEC §14) — optional
Sign-up validates the username **format** live (`Username` zod from contracts)
and surfaces the server's uniqueness verdict on the 409 at submit. A
`GET /auth/username-available?u=` would enable live uniqueness feedback. Honest
without it; purely a UX nicety.

## 6. Portal origin CORS (infra/config)
The portal calls `services/api` from the browser with the signed-in bearer
token (`NEXT_PUBLIC_API_BASE_URL`). The API must allow the portal origin via
CORS (and the R2 presigned-PUT target must accept the browser PUT). Dev uses the
labeled dev storage adapter + `_dev/objects` sink, which works same-origin-free.

## 7. `nav.ts` ownership note (coordination, not a code change)
`src/components/nav.ts` (shared scaffold) tags `/songs` `owner: "campaigns"`, but
this agent's task assigned `app/songs` to **auth/upload**, and this agent built
`src/app/songs/page.tsx` + `SongsManager`. `nav.ts` was **not edited** (it's
shared). The lead should confirm the Songs route isn't also built by the
campaigns agent to avoid a collision.

## 8. Public auth route prefixes — already present (no action)
`PUBLIC_PATH_PREFIXES` in `src/lib/session.tsx` already lists `/sign-in`,
`/sign-up`, `/recover`, `/verify-email`, which covers every auth route this agent
added — so the route guard lets them through with no edit to the shared session
layer.
