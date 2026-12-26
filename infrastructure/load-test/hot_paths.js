/**
 * k6 load test for the song.money Rhythm API hot paths (SPEC §20 performance,
 * §21 phase-7 "load testing"). This is the PREFERRED harness when k6 is
 * installed (`brew install k6`); `loadtest.mjs` is the zero-dependency fallback
 * that mirrors it.
 *
 * Scenarios (weighted mix of the hot read + write endpoints):
 *   - catalog browse / detail            (GET  /catalog)                 read
 *   - per-song & global leaderboards      (GET  /leaderboards)            read
 *   - song unlock                         (POST /unlocks)                write (auth)
 *   - ranked score submit (2-step)        (POST /sessions → POST /scores) write (auth)
 *
 * SAFETY: point BASE_URL at LOCAL or STAGING. Never a live production
 * user-facing stack without the owner's explicit go (GATED — see README.md).
 * Writes require a real Supabase JWT (AUTH_TOKEN) + a seeded published song
 * (SONG_ID). With neither set, only the public reads + health run.
 *
 * Run:
 *   k6 run -e BASE_URL=http://localhost:8787 infrastructure/load-test/hot_paths.js
 *   k6 run -e BASE_URL=... -e AUTH_TOKEN=<jwt> -e SONG_ID=<uuid> \
 *          -e DIFFICULTY=normal -e CHART_VERSION=1 infrastructure/load-test/hot_paths.js
 *
 * Tunables (env): VUS (default 20), DURATION (default 30s).
 */
import http from "k6/http";
import { check, sleep, group } from "k6";
import { Rate, Trend } from "k6/metrics";

const BASE_URL = (__ENV.BASE_URL || "http://localhost:8787").replace(/\/$/, "");
const AUTH_TOKEN = __ENV.AUTH_TOKEN || "";
const SONG_ID = __ENV.SONG_ID || "";
const DIFFICULTY = __ENV.DIFFICULTY || "normal";
const CHART_VERSION = Number(__ENV.CHART_VERSION || 1);
const VUS = Number(__ENV.VUS || 20);
const DURATION = __ENV.DURATION || "30s";

const readErrors = new Rate("read_errors");
const writeErrors = new Rate("write_errors");
const catalogTrend = new Trend("catalog_ms", true);
const leaderboardTrend = new Trend("leaderboard_ms", true);
const submitTrend = new Trend("submit_ms", true);

const authJson = () => ({
  "Content-Type": "application/json",
  ...(AUTH_TOKEN ? { Authorization: `Bearer ${AUTH_TOKEN}` } : {}),
});

export const options = {
  scenarios: {
    hot: { executor: "constant-vus", vus: VUS, duration: DURATION },
  },
  thresholds: {
    // Read SLOs (SPEC §20): paginated reads should be snappy.
    catalog_ms: ["p(95)<400"],
    leaderboard_ms: ["p(95)<500"],
    read_errors: ["rate<0.01"],
    // A non-flagged ranked submit should complete well under a second.
    submit_ms: ["p(95)<800"],
    http_req_failed: ["rate<0.05"],
  },
};

function doReads() {
  group("reads", () => {
    const browse = http.get(`${BASE_URL}/catalog?limit=20&sort=newest`);
    catalogTrend.add(browse.timings.duration);
    readErrors.add(browse.status >= 500 || browse.status === 0);
    check(browse, { "catalog 200": (r) => r.status === 200 });

    if (SONG_ID) {
      const detail = http.get(`${BASE_URL}/catalog/${SONG_ID}`);
      catalogTrend.add(detail.timings.duration);
      readErrors.add(detail.status >= 500);

      const lbSong = http.get(`${BASE_URL}/leaderboards?scope=song&song_id=${SONG_ID}&limit=50`);
      leaderboardTrend.add(lbSong.timings.duration);
      readErrors.add(lbSong.status >= 500);
    }
    const lbGlobal = http.get(`${BASE_URL}/leaderboards?scope=global&limit=50`);
    leaderboardTrend.add(lbGlobal.timings.duration);
    readErrors.add(lbGlobal.status >= 500);
    check(lbGlobal, { "leaderboard 200": (r) => r.status === 200 });
  });
}

function doWrites() {
  if (!(AUTH_TOKEN && SONG_ID)) return; // writes require real auth + a seeded song
  group("writes", () => {
    // Unlock (idempotent; a replay returns already_unlocked, no charge).
    const unlock = http.post(`${BASE_URL}/unlocks`, JSON.stringify({ song_id: SONG_ID }), {
      headers: { ...authJson(), "Idempotency-Key": `${__VU}-${__ITER}-${Date.now()}` },
    });
    writeErrors.add(unlock.status >= 500);

    // Ranked submit: open a session, then submit a recomputed score. 429 on the
    // session open is the anti-abuse gate firing — NOT an error (SPEC §16).
    const open = http.post(
      `${BASE_URL}/sessions`,
      JSON.stringify({ song_id: SONG_ID, difficulty: DIFFICULTY, chart_version: CHART_VERSION }),
      { headers: authJson() },
    );
    if (open.status === 201) {
      const sessionId = open.json("session_id");
      const submit = http.post(
        `${BASE_URL}/scores`,
        JSON.stringify({
          session_id: sessionId,
          input_events: [
            { lane: 0, t_ms: 100 },
            { lane: 1, t_ms: 600 },
            { lane: 2, t_ms: 1100 },
            { lane: 3, t_ms: 1600 },
          ],
          client_reported: {
            score: 980000,
            accuracy: 0.98,
            max_combo: 420,
            grade: "S",
            full_combo: false,
            perfect_play: false,
          },
        }),
        { headers: authJson() },
      );
      submitTrend.add(submit.timings.duration);
      writeErrors.add(submit.status >= 500);
    } else {
      writeErrors.add(open.status >= 500);
    }
  });
}

export default function () {
  doReads();
  doWrites();
  sleep(0.2);
}
