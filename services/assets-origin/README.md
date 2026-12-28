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

## Production (R2 + CDN)

The origin is intentionally dumb static hosting, so production is object storage:

1. Sync the `songs/` tree to an R2 bucket (immutable keys — chart content is
   content-hashed, audio is per-song):
   ```bash
   rclone sync ./assets/songs r2:songmoney-assets/songs
   ```
2. Front the bucket with a CDN (Cloudflare) and set the game's
   `SONGMONEY_ASSET_BASE_URL` (or `api_config.build.json`'s `asset_base_url`) to the
   CDN origin.
3. Assets are served `Cache-Control: immutable` (see `server.mjs`) — safe because
   a chart/audio URL never changes content for a given song+version.

No secrets live here; the origin serves public, read-only, already-cleared assets.
Rights/compliance gating happens upstream in the catalog API before a song is
published and its assets are synced.
