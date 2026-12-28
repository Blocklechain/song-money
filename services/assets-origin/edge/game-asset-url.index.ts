// POST /functions/v1/game-asset-url   { id, difficulties?: ["easy","medium","hard"] }
//   (GET with ?id=&difficulties=easy,medium,hard also works)
//
// Trades a rhythm-game song id for short-lived presigned R2 GET URLs for that
// song's charts + playable audio. The gameplay-asset bucket (song-game) stays
// PRIVATE — no public domain — exactly like the catalogue audio in `song`; the
// client fetches these URLs straight from R2 (zero egress). This is the game's
// equivalent of stream-url, minus the per-track DB lookup: game assets are keyed
// by a stable id on disk, not a tracks row.
//
// No user session is required (gameplay charts/audio are not per-user), but the
// Supabase gateway still requires the publishable anon key, so a bare internet
// caller without the app key cannot enumerate the catalogue. A short TTL bounds
// any leaked URL.
import { presignGet, r2Config } from "../_shared/r2.ts";
import { optional, optionalInt } from "../_shared/env.ts";
import { asString, error, json, preflight, readJson } from "../_shared/http.ts";

const TTL_SECONDS = optionalInt("R2_GAME_PRESIGN_TTL_SECONDS", 600);
// Dedicated PUBLIC-less gameplay-asset bucket, separate from the masters bucket.
const GAME_BUCKET = optional("R2_GAME_BUCKET", "song-game");
const ID = /^[A-Za-z0-9_]{1,80}$/;
const DIFFICULTIES = ["easy", "medium", "hard"];

Deno.serve(async (req: Request): Promise<Response> => {
  const early = preflight(req);
  if (early) return early;
  if (req.method !== "POST" && req.method !== "GET") {
    return error(req, 405, "Use POST or GET.");
  }
  try {
    const body = await readJson(req);
    const id = asString(body.id);
    if (!id || !ID.test(id)) {
      return error(req, 400, "id must match [A-Za-z0-9_] (1-80 chars).");
    }
    // Accept a JSON array or a comma-separated string; default to all three.
    let requested: string[];
    if (Array.isArray(body.difficulties)) {
      requested = body.difficulties.map(String);
    } else {
      const s = asString(body.difficulties);
      requested = s ? s.split(",").map((x) => x.trim()) : DIFFICULTIES.slice();
    }
    const diffs = requested.filter((d) => DIFFICULTIES.includes(d));
    if (diffs.length === 0) {
      return error(req, 400, "no valid difficulties (easy|medium|hard).");
    }

    // Presign against the game bucket by overriding the default config bucket.
    const cfg = { ...r2Config(), bucket: GAME_BUCKET };
    const charts: Record<string, string> = {};
    for (const d of diffs) {
      const signed = await presignGet(`songs/${id}/${d}.json`, {
        ttlSeconds: TTL_SECONDS,
        config: cfg,
      });
      charts[d] = signed.url;
    }
    const audio = await presignGet(`songs/${id}/audio.ogg`, {
      ttlSeconds: TTL_SECONDS,
      config: cfg,
    });

    return json(req, {
      ok: true,
      id,
      charts,
      audio: audio.url,
      ttl_seconds: audio.ttlSeconds,
      expires_at: audio.expiresAt,
    });
  } catch (e) {
    console.error("game-asset-url failed", e);
    return error(req, 500, "Could not sign asset URLs.");
  }
});
