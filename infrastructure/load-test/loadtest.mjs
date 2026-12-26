#!/usr/bin/env node
/**
 * Dependency-free load driver for the song.money Rhythm API (SPEC §20
 * performance, §21 phase-7 "load testing"). Uses Node 20's built-in global
 * `fetch` — NO npm install, so it runs anywhere Node runs even when k6 is not
 * available (the k6 script `hot_paths.js` is the preferred harness when k6 is
 * installed; this mirrors it for zero-dependency environments).
 *
 * It drives a weighted mix of the hot read/write endpoints — catalog browse,
 * per-song/global leaderboards (reads) and ranked score submission + unlock
 * (writes) — at a fixed concurrency for a fixed duration, then prints a JSON
 * report with throughput and per-scenario latency quantiles.
 *
 * SAFETY: targets whatever BASE_URL you point it at. Point it at LOCAL or a
 * STAGING stack — never a live production user-facing stack without the owner's
 * explicit go (GATED, see README.md). It only sends well-formed requests; it is
 * a performance probe, not an attack tool.
 *
 * Usage:
 *   BASE_URL=http://localhost:8787 PROFILE=smoke node loadtest.mjs
 *   BASE_URL=... PROFILE=hot AUTH_TOKEN=<supabase-jwt> VUS=25 DURATION_S=30 node loadtest.mjs
 *
 * Env:
 *   BASE_URL     target API base (default http://localhost:8787)
 *   PROFILE      smoke | reads | hot          (default smoke)
 *   VUS          concurrent virtual users      (default 10)
 *   DURATION_S   test duration in seconds      (default 15)
 *   AUTH_TOKEN   bearer token for authed write scenarios (reads/hot)
 *   SONG_ID      a published song uuid for catalog-detail / leaderboard reads
 *   CHART_ID     a chart uuid for leaderboard reads
 *   WARMUP_S     seconds of un-recorded warmup  (default 2)
 */

const BASE_URL = (process.env.BASE_URL ?? "http://localhost:8787").replace(/\/$/, "");
const PROFILE = process.env.PROFILE ?? "smoke";
const VUS = Number(process.env.VUS ?? 10);
const DURATION_S = Number(process.env.DURATION_S ?? 15);
const WARMUP_S = Number(process.env.WARMUP_S ?? 2);
const AUTH_TOKEN = process.env.AUTH_TOKEN ?? "";
const SONG_ID = process.env.SONG_ID ?? "";
const CHART_ID = process.env.CHART_ID ?? "";
const DIFFICULTY = process.env.DIFFICULTY ?? "normal";
const CHART_VERSION = Number(process.env.CHART_VERSION ?? 1);

/** A scenario: name, weight (relative pick probability), and a request factory. */
function buildScenarios() {
  const authHeaders = AUTH_TOKEN ? { authorization: `Bearer ${AUTH_TOKEN}` } : {};

  const reads = [
    {
      name: "catalog_browse",
      weight: 5,
      make: () => ({ path: `/catalog?limit=20&sort=newest`, method: "GET" }),
    },
    {
      name: "catalog_detail",
      weight: 2,
      enabled: !!SONG_ID,
      make: () => ({ path: `/catalog/${SONG_ID}`, method: "GET" }),
    },
    {
      name: "leaderboard_song",
      weight: 3,
      enabled: !!SONG_ID,
      make: () => ({ path: `/leaderboards?scope=song&song_id=${SONG_ID}&limit=50`, method: "GET" }),
    },
    {
      name: "leaderboard_global",
      weight: 2,
      make: () => ({ path: `/leaderboards?scope=global&limit=50`, method: "GET" }),
    },
  ];

  // Write scenarios need a valid Supabase JWT (AUTH_TOKEN) + a seeded published
  // song (SONG_ID). They are DISABLED unless those are provided — the harness
  // never fabricates auth. The full ranked write is a two-step flow (open a
  // session, then submit a recomputed score) so it exercises BOTH anti-abuse
  // gates (sessions + scores rate limiters, SPEC §16).
  const writes = [
    {
      name: "unlock_song",
      weight: 2,
      enabled: !!(AUTH_TOKEN && SONG_ID),
      make: () => ({
        path: `/unlocks`,
        method: "POST",
        headers: { "content-type": "application/json", ...authHeaders },
        extraHeaders: { "idempotency-key": cryptoId() },
        body: JSON.stringify({ song_id: SONG_ID }),
      }),
    },
    {
      name: "submit_score",
      weight: 3,
      enabled: !!(AUTH_TOKEN && SONG_ID),
      // Two-step: returns a sub-request plan the runner executes in order.
      twoStep: true,
      make: () => ({
        open: {
          path: `/sessions`,
          method: "POST",
          headers: { "content-type": "application/json", ...authHeaders },
          body: JSON.stringify({ song_id: SONG_ID, difficulty: DIFFICULTY, chart_version: CHART_VERSION }),
        },
        // Built from the opened session's id by the runner.
        submit: (sessionId) => ({
          path: `/scores`,
          method: "POST",
          headers: { "content-type": "application/json", ...authHeaders },
          body: JSON.stringify({
            session_id: sessionId,
            // Minimal plausible input stream; the server RE-COMPUTES the
            // authoritative score from these, so they are inputs to validate,
            // not a trusted score (SPEC §16).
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
        }),
      }),
    },
  ];

  const health = [{ name: "health_live", weight: 1, make: () => ({ path: `/health/live`, method: "GET" }) }];

  let pool;
  if (PROFILE === "smoke") pool = health;
  else if (PROFILE === "reads") pool = [...reads, ...health];
  else if (PROFILE === "hot") pool = [...reads, ...writes, ...health];
  else {
    console.error(`unknown PROFILE "${PROFILE}" (expected smoke | reads | hot)`);
    process.exit(2);
  }
  return pool.filter((s) => s.enabled !== false);
}

function cryptoId() {
  return (globalThis.crypto?.randomUUID?.() ?? `${Date.now()}-${Math.random()}`).toString();
}

/** Weighted random pick. */
function picker(scenarios) {
  const total = scenarios.reduce((a, s) => a + s.weight, 0);
  return () => {
    let r = Math.random() * total;
    for (const s of scenarios) {
      r -= s.weight;
      if (r <= 0) return s;
    }
    return scenarios[scenarios.length - 1];
  };
}

function quantile(sorted, q) {
  if (sorted.length === 0) return 0;
  if (sorted.length === 1) return sorted[0];
  const pos = (sorted.length - 1) * q;
  const lo = Math.floor(pos);
  const hi = Math.ceil(pos);
  if (lo === hi) return sorted[lo];
  return sorted[lo] * (hi - pos) + sorted[hi] * (pos - lo);
}

async function doFetch(spec) {
  const headers = { ...(spec.headers ?? {}), ...(spec.extraHeaders ?? {}) };
  try {
    const res = await fetch(`${BASE_URL}${spec.path}`, { method: spec.method, headers, body: spec.body });
    const text = await res.text(); // drain so the socket frees for keep-alive
    return { status: res.status, text };
  } catch {
    return { status: 0, text: "" }; // network/connection error
  }
}

async function oneRequest(scenario, stats, recording) {
  const plan = scenario.make();
  const start = performance.now();
  let status = 0;
  if (scenario.twoStep) {
    const opened = await doFetch(plan.open);
    if (opened.status >= 200 && opened.status < 300) {
      let sessionId = "";
      try {
        sessionId = JSON.parse(opened.text).session_id ?? "";
      } catch {
        /* ignore parse errors; submit will fail honestly */
      }
      status = (await doFetch(plan.submit(sessionId))).status;
    } else {
      status = opened.status; // session open was rate-limited / rejected
    }
  } else {
    status = (await doFetch(plan)).status;
  }
  const ms = performance.now() - start;
  if (!recording) return;
  const bucket = (stats.byScenario[scenario.name] ??= { count: 0, errors: 0, samples: [], statuses: {} });
  bucket.count += 1;
  bucket.statuses[status] = (bucket.statuses[status] ?? 0) + 1;
  if (status === 0 || status >= 500) bucket.errors += 1;
  bucket.samples.push(ms);
  stats.all.push(ms);
}

async function virtualUser(pick, stats, deadline, recordingFrom) {
  while (performance.now() < deadline) {
    const scenario = pick();
    await oneRequest(scenario, stats, performance.now() >= recordingFrom);
  }
}

function summariseScenario(name, b) {
  const sorted = [...b.samples].sort((a, c) => a - c);
  return {
    scenario: name,
    requests: b.count,
    errors: b.errors,
    error_rate: b.count ? +(b.errors / b.count).toFixed(4) : 0,
    statuses: b.statuses,
    latency_ms: {
      min: +sorted[0]?.toFixed(2) || 0,
      p50: +quantile(sorted, 0.5).toFixed(2),
      p90: +quantile(sorted, 0.9).toFixed(2),
      p95: +quantile(sorted, 0.95).toFixed(2),
      p99: +quantile(sorted, 0.99).toFixed(2),
      max: +(sorted[sorted.length - 1] ?? 0).toFixed(2),
    },
  };
}

async function main() {
  const scenarios = buildScenarios();
  if (scenarios.length === 0) {
    console.error("no scenarios enabled — provide AUTH_TOKEN / SONG_ID / CHART_ID for the chosen profile");
    process.exit(2);
  }
  const pick = picker(scenarios);
  const stats = { all: [], byScenario: {} };

  console.error(
    `[loadtest] target=${BASE_URL} profile=${PROFILE} vus=${VUS} duration=${DURATION_S}s warmup=${WARMUP_S}s ` +
      `scenarios=[${scenarios.map((s) => s.name).join(", ")}]`,
  );

  const now = performance.now();
  const recordingFrom = now + WARMUP_S * 1000;
  const deadline = recordingFrom + DURATION_S * 1000;
  const wallStart = Date.now();

  await Promise.all(Array.from({ length: VUS }, () => virtualUser(pick, stats, deadline, recordingFrom)));

  const wallMs = Date.now() - wallStart - WARMUP_S * 1000;
  const totalReq = stats.all.length;
  const totalErr = Object.values(stats.byScenario).reduce((a, b) => a + b.errors, 0);
  const sortedAll = [...stats.all].sort((a, b) => a - b);

  const report = {
    target: BASE_URL,
    profile: PROFILE,
    vus: VUS,
    duration_s: DURATION_S,
    recorded_window_s: +(wallMs / 1000).toFixed(2),
    total_requests: totalReq,
    throughput_rps: +(totalReq / (wallMs / 1000)).toFixed(1),
    total_errors: totalErr,
    error_rate: totalReq ? +(totalErr / totalReq).toFixed(4) : 0,
    overall_latency_ms: {
      p50: +quantile(sortedAll, 0.5).toFixed(2),
      p95: +quantile(sortedAll, 0.95).toFixed(2),
      p99: +quantile(sortedAll, 0.99).toFixed(2),
      max: +(sortedAll[sortedAll.length - 1] ?? 0).toFixed(2),
    },
    scenarios: Object.entries(stats.byScenario).map(([n, b]) => summariseScenario(n, b)),
    generated_at: new Date().toISOString(),
  };

  // Machine-readable report to stdout; human log already on stderr.
  console.log(JSON.stringify(report, null, 2));
  // Non-zero exit if the run saw a high server-error rate, so CI can gate.
  if (report.error_rate > 0.05) process.exitCode = 1;
}

main().catch((e) => {
  console.error("[loadtest] fatal", e);
  process.exit(1);
});
