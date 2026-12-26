# apps/leaderboards — Public Leaderboards (Next.js)

**Phase 4 — the public, read-only competitive surface (SPEC §2C).** Server-rendered,
fast, mobile-friendly, SEO-indexable rankings for song.money Rhythm.

Scores shown here are the **server-recomputed** scores (SPEC §16, `docs/SCORING.md`,
`docs/LEADERBOARDS.md`) — flagged/removed entries are hidden upstream by the API, so
only accepted, non-flagged results ever reach this website.

## Pages

| Route | What |
|---|---|
| `/` | Home — global rankings + popular songs + download CTA |
| `/songs` | Catalog index (every published song) |
| `/songs/[songId]` | Per-song board (best score per player across difficulties) |
| `/songs/[songId]/[difficulty]` | Per-difficulty (per-chart) board |
| `/players/[handle]` | Public player profile (stats + best entries) |
| `/r/[id]` | Shareable result card (canonical URL from `ShareableResult.share_path`) |
| `/sitemap.xml`, `/robots.txt` | SEO |
| `opengraph-image` routes | Dynamic OpenGraph/Twitter social-preview cards |

## Data

Consumes the `services/api` read endpoints (`GET /leaderboards`,
`GET /leaderboards/players/:handle`, `GET /scores/:id/share`, `GET /catalog`) using the
shared DTOs from `@songmoney/contracts` — every live response is parsed through the
canonical Zod schema (`src/lib/api.ts`).

## Config (env)

See `.env.example`. All optional for local dev:

| Var | Default | Purpose |
|---|---|---|
| `LEADERBOARDS_API_BASE_URL` | `http://localhost:8787` | API base (server-side only) |
| `LEADERBOARDS_FIXTURES` | *(fixtures on)* | `0`/`false` to use the live API |
| `LEADERBOARDS_SITE_URL` | `http://localhost:3002` | Canonical origin (OG/sitemap) |
| `NEXT_PUBLIC_GAME_DOWNLOAD_URL` | `https://song.money/play` | Download CTA target |

With nothing configured the site runs on **clearly-labelled DEV FIXTURES**
(`src/lib/fixtures.ts`, a labelled dev adapter per SPEC §24 — a banner marks it; never
a silent mock), so `next build` and `next dev` work with no backend.

## Develop / build / test

```bash
npm install                                   # from repo root (workspaces)
npm run dev   --workspace @songmoney/leaderboards   # http://localhost:3002
npm run build --workspace @songmoney/leaderboards   # production build
npm run test  --workspace @songmoney/leaderboards   # vitest (format + fixtures + render + route smoke)
```
