# song.money Rhythm

A mobile-first **rhythm gaming platform** where independent artists turn their original music into
playable rhythm games, and players discover music through competitive gameplay. Artists upload
mastered tracks → an audio-analysis engine auto-generates Easy/Medium/Hard charts → players compete
for hiscores and discover new artists. Funded by Apple IAP. **No crypto. No DAW. No Spotify/SoundCloud
API.**

**`docs/SPEC.md` is the authoritative product & engineering spec — read it first.**

## Stack (SPEC §17)
- **Game:** Godot 4.7 (iOS-first), dedicated audio clock, reactive visualizers.
- **Backend API:** TypeScript + Hono (REST, zod-validated, structured logging).
- **DB / auth:** Supabase (Postgres + Auth; username/password + passkeys, case-insensitive unique usernames; RLS).
- **Storage:** Cloudflare R2 (private masters, transcoded audio, artwork, previews, charts).
- **Processing:** Python (librosa + ffmpeg), Postgres-backed job queue, quality-aware auto-charting.
- **Web:** Next.js (artist portal + public leaderboards).

## Monorepo layout
```
apps/game            Godot 4 game (Phase 2+)
apps/artist-portal   Next.js artist upload + campaigns (Phase 6)
apps/leaderboards    Next.js public read-only leaderboards (Phase 4)
services/api         Hono REST API (module-per-folder)
services/chart-worker  Python: ffmpeg transcode + librosa analysis + chart generation + job pipeline
packages/contracts   shared schemas/DTOs/enums/chart-format (source of truth for shapes)
packages/shared      shared TS utilities
packages/ui          shared web component library (later)
supabase/migrations  versioned schema + RLS + seed
infrastructure       local dev + ops
docs                 SPEC.md, ARCHITECTURE.md, DATA_MODEL.md, CHART_FORMAT.md, LOCAL_DEV.md
tests                cross-cutting / integration tests
```

## Build phases (each shipped as its own workflow → TestFlight) — SPEC §21
1. **Backbone** — monorepo, contracts, schema, auth, R2 upload, ffmpeg transcode, auto-charting, processing state machine, moderation scaffolding, local dev + integration tests  ← in progress
2. Playable core · 3. Catalog + economy · 4. Leaderboards · 5. Progression + visualizers ·
6. Campaign platform · 7. Production + App Store → TestFlight.
