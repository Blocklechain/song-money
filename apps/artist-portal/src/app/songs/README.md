# app/songs/ — Song management

**Owner: `campaigns` build agent.**

Manage the artist's own catalog (SPEC §2B, §7, §13): list songs (`GET /songs`),
per-song detail (`GET /songs/:id`), visualizer + palette selection, and public
discovery links (`POST /songs/:id/external-links`, validated via
`POST /external-links/validate`). External links are **pasted public URLs with
optional keyless oEmbed** — never an authenticated Spotify/SoundCloud API, and
oEmbed is never required to save a link.

Use `useApi()` + the `@songmoney/contracts` songs / external-links DTOs and the
shared `@/components/ui` primitives (`DataTable`, `Card`, `Select`, …).
