# app/upload/ — Upload & auto-charting

**Owner: `auth/upload` build agent.**

The master + artwork upload flow (SPEC §2B, §6, §15, §18): presigned R2 upload
(`POST /uploads/presign`), create-song (`POST /songs`, reserves an upload
token), the **mandatory rights attestation**, and live processing status
(`/processing/*`) through the chart pipeline.

Audio is **always** the artist's uploaded master — never Spotify/SoundCloud
audio (SPEC §13). Use `useApi()` + the `@songmoney/contracts` upload/songs DTOs.
Reuse `@/components/ui` primitives; show progress with `useLoadingBar()`.
