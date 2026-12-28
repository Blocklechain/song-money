# @songmoney/assets-origin

Static origin for **streamed song assets** — the per-difficulty chart JSON and the
playable `.ogg` for each catalog song. The catalog **API** (`services/api`) serves
song *metadata*; the large binaries stream from here.

This is the **dev stand-in** for the production origin (Cloudflare R2 + CDN). The
client's `SongDownloader` (`apps/game/scripts/net/song_downloader.gd`) hits the
same paths against either, so going to production is a **base-URL swap** — no client
change.

## Layout (the contract)

Mirrors `GameScene.song_cache_paths` exactly:

```
/songs/<song_id>/<difficulty>.json   # chart (easy|medium|hard), validated by the client
/songs/<song_id>/audio.ogg           # playable audio (Ogg Vorbis)
/manifest.json                       # index of streamable songs (tooling/health)
/healthz                             # liveness
```

## Run locally

```bash
# Point it at a directory that CONTAINS a songs/ subdir (e.g. the auto-charter output).
ASSETS_DIR=/path/to/assets PORT=8788 node server.mjs
ASSETS_DIR=/path/to/assets node build-manifest.mjs   # (re)build manifest.json
```

Then point the game at it:

```bash
SONGMONEY_ASSET_BASE_URL=http://127.0.0.1:8788 godot --path apps/game
```

`SONGMONEY_ASSET_BASE_URL` is read by `ApiConfig` (env → `user://api_config.json`
`asset_base_url` → bundled `res://api_config.build.json` → falls back to the API
`base_url`). A shipped build injects it from CI, same as `SONGMONEY_API_BASE_URL`.

## Populating assets (auto-charter)

Charts + `.ogg` are produced by `auto_chart.py` (ffmpeg onset detection → chart
JSON + native-Vorbis `.ogg`), which writes the origin layout directly. It ranks
onsets by strength and fills gaps per difficulty for a real easy≪medium≪hard
spread, validates every chart's shape, and is re-runnable (skips already-charted
songs; re-charts when the algorithm version changes, reusing the `.ogg`).

```bash
OUT_DIR=./public SRC_DIR=/music/emblade ID_PREFIX=emblade_ python3 auto_chart.py
```

`SRC_DIR`/`SRC_GLOB`/`ID_PREFIX`/`LIMIT` are env-configured (see the script header).
Needs `ffmpeg` + `numpy`.

## Production (R2 public bucket)

The origin is intentionally dumb static hosting, so production is a **public** R2
bucket. Gameplay assets (charts + playable audio) are non-sensitive and served
directly — the private masters live in a SEPARATE bucket and are never public.

- **Account:** `d9a19111b0904aa3a8f296e1f92307a0`
- **Public asset bucket:** `song-game`  (CORS: GET/HEAD `*`)
- **Private masters bucket:** `song`  (presigned-only; DO NOT make public)
- **Creds:** S3 keypair in `/opt/blockle/secrets/songmoney-r2.env` on `blockle-box`.
  (The keypair can create buckets, set CORS, and upload, but CANNOT enable the
  public domain — that needs a Cloudflare API token or the dashboard.)

### 1. Upload assets (`upload_r2.py`)

Keys land at `songs/<id>/{easy,medium,hard}.json` + `audio.ogg`. Credentials are
piped in on stdin so they never hit disk or argv:

```bash
ssh blockle-box 'cat /opt/blockle/secrets/songmoney-r2.env' \
  | SONGS_DIR="$HOME/Library/Application Support/Godot/app_userdata/song.money/songs" \
    BUCKET=song-game python3 upload_r2.py
```

Idempotent (skips objects already present at the same size; `FORCE=1` re-puts,
`ONLY=id1,id2` limits). Mac→R2 direct — R2 ingress is free.

### 2. Enable public access (one-time, dashboard or Cloudflare API)

- **Dashboard:** R2 → `song-game` → Settings → *Public Development URL* → Enable.
  Cloudflare assigns `https://pub-<hash>.r2.dev`. (Or connect a custom domain,
  e.g. `game-assets.song.money`.)
- **API (needs a `cfat_` R2 token):**
  `PUT /accounts/<acc>/r2/buckets/song-game/domains/managed  {"enabled":true}`

### 3. Point the client at it

Set the game's `SONGMONEY_ASSET_BASE_URL` (or `api_config.build.json`'s
`asset_base_url`) to the public domain. `SongDownloader` GETs
`<base>/songs/<id>/<difficulty>.json` + `audio.ogg` — no client change.

Assets are served `Cache-Control: immutable` — safe because a chart/audio URL
never changes content for a given song. Rights/compliance gating happens upstream
before a song's assets are uploaded.
