// song.money asset origin — a zero-dependency static server for streamed song
// assets (per-difficulty chart JSON + playable .ogg). This is the DEV stand-in
// for the production origin (Cloudflare R2 + CDN); the client's SongDownloader
// hits the exact same paths against either, so going live is a base-URL swap
// (see README.md). Metadata still comes from the catalog API — this serves only
// the big binaries.
//
// Layout it serves (matching GameScene.song_cache_paths):
//   /songs/<song_id>/<difficulty>.json   chart
//   /songs/<song_id>/audio.ogg           audio
//   /manifest.json                       index of available songs
//   /healthz                             liveness
//
// Run:  ASSETS_DIR=/path/to/songs PORT=8788 node server.mjs
import { createServer } from "node:http";
import { stat, readFile } from "node:fs/promises";
import { join, normalize, extname } from "node:path";

const ROOT = process.env.ASSETS_DIR || join(process.cwd(), "public");
const PORT = parseInt(process.env.PORT || "8788", 10);

const TYPES = {
  ".json": "application/json; charset=utf-8",
  ".ogg": "audio/ogg",
};

function send(res, code, body, headers = {}) {
  res.writeHead(code, {
    "access-control-allow-origin": "*",
    "access-control-allow-methods": "GET, HEAD, OPTIONS",
    "cache-control": code === 200 ? "public, max-age=31536000, immutable" : "no-store",
    ...headers,
  });
  res.end(body);
}

const server = createServer(async (req, res) => {
  if (req.method === "OPTIONS") return send(res, 204, "");
  if (req.method !== "GET" && req.method !== "HEAD") return send(res, 405, "method not allowed");

  const url = new URL(req.url, "http://x");
  let path = decodeURIComponent(url.pathname);

  if (path === "/healthz") return send(res, 200, "ok", { "content-type": "text/plain" });

  // Confine to ROOT: normalize and reject any traversal.
  const rel = normalize(path).replace(/^(\.\.(\/|\\|$))+/, "").replace(/^\/+/, "");
  const file = join(ROOT, rel);
  if (!file.startsWith(ROOT)) return send(res, 403, "forbidden");

  try {
    const info = await stat(file);
    if (!info.isFile()) return send(res, 404, "not found");
    const type = TYPES[extname(file).toLowerCase()] || "application/octet-stream";
    if (req.method === "HEAD") {
      return send(res, 200, "", { "content-type": type, "content-length": String(info.size) });
    }
    const body = await readFile(file);
    return send(res, 200, body, { "content-type": type, "content-length": String(info.size) });
  } catch {
    return send(res, 404, "not found");
  }
});

server.listen(PORT, () => {
  console.log(`[assets-origin] serving ${ROOT} on http://127.0.0.1:${PORT}`);
});
