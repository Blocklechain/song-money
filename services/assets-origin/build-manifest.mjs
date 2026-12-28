// Build manifest.json for the asset origin by scanning the songs directory.
// Each song dir that has audio.ogg + at least one <difficulty>.json becomes an
// entry: { id, difficulties[], bytes, audio_duration_ms }. The client's catalog
// still drives discovery; this manifest is for tooling, health checks, and a
// future "what's available on the origin" probe.
//
// Run:  ASSETS_DIR=/path/to/songs node build-manifest.mjs
import { readdir, stat, readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";

const ROOT = process.env.ASSETS_DIR || join(process.cwd(), "public");
const DIFFS = ["easy", "medium", "hard"];

const songsDir = join(ROOT, "songs");
const songs = [];
let entries = [];
try {
  entries = await readdir(songsDir, { withFileTypes: true });
} catch {
  console.error(`[build-manifest] no songs dir at ${songsDir}`);
  process.exit(1);
}

for (const e of entries) {
  if (!e.isDirectory()) continue;
  const dir = join(songsDir, e.name);
  let audio;
  try {
    audio = await stat(join(dir, "audio.ogg"));
  } catch {
    continue; // no audio → not streamable
  }
  const difficulties = [];
  let duration = 0;
  for (const d of DIFFS) {
    try {
      const text = await readFile(join(dir, `${d}.json`), "utf8");
      const chart = JSON.parse(text);
      difficulties.push(d);
      duration = Math.max(duration, chart.audio_duration_ms | 0);
    } catch {
      /* missing difficulty is fine */
    }
  }
  if (!difficulties.length) continue;
  songs.push({
    id: e.name,
    difficulties,
    bytes: audio.size,
    audio_duration_ms: duration,
  });
}

songs.sort((a, b) => a.id.localeCompare(b.id));
const manifest = { version: 1, count: songs.length, songs };
await writeFile(join(ROOT, "manifest.json"), JSON.stringify(manifest, null, 0));
console.log(`[build-manifest] ${songs.length} songs → ${join(ROOT, "manifest.json")}`);
