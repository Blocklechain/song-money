# song.money — public site (Emblade catalogue + game links)

Static site served at **https://song.money** (nginx, `/opt/songmoney/web` on the
box). Replaced the old Flutter Stage-0 web app.

- `index.html` / `styles.css` / `app.js` — the catalogue + sticky player + "Get the
  game" (Android APK sideload + iOS).
- `catalog.json` — **generated** at deploy from `apps/game/data/emblade_catalog.json`
  (`[{id,title}]`); the player streams `/songs/<id>/audio.ogg`.
- Songs (charts + ogg) live at `/opt/songmoney/songs/` and are served by the nginx
  `location /songs/` (CORS, range, immutable cache) — the SAME origin the game's
  SongDownloader streams from (`SONGMONEY_ASSET_BASE_URL=https://song.money`).
- APK at `/opt/songmoney/web/download/songmoney.apk` (debug-signed, sideload).

## Deploy
Build catalog.json from the game catalogue, rsync the site to the box web root,
add the nginx `/songs/` + `/download/*.apk` locations (already in the vhost), reload.
