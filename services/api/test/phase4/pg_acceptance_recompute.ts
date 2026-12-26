/**
 * REAL recompute + disposition for the real-Postgres Phase-4 acceptance e2e
 * (tests/e2e/test_e2e_phase4_leaderboards.py). SPEC §16, §21, §24.
 *
 * The leaderboard score is the SERVER recompute of the submitted events; the
 * client number is never trusted. This runner reduces one submission exactly as
 * `services/api/src/modules/scores/service.ts::submitScore` does — the CANONICAL
 * recompute (recompute.ts) + the pure disposition (submission.ts) — and prints
 * the authoritative values the Python harness then persists via the `submit_score`
 * RPC against REAL Postgres. Keeping all SCORING + DISPOSITION decisions in this
 * one TS path means the e2e exercises production logic, not a Python reimpl.
 *
 * Usage (tsx, no build step):
 *   node_modules/.bin/tsx services/api/test/phase4/pg_acceptance_recompute.ts <input.json>
 * where <input.json> = { chart, input_events, client_score, rate_limited? }.
 * Prints one JSON object to stdout.
 */
import { readFileSync } from "node:fs";
import type { Chart, InputEvent } from "@songmoney/contracts";
import { recompute } from "../../src/modules/scores/recompute.js";
import { disposition, toAccuracyPct } from "../../src/modules/scores/submission.js";

interface Input {
  chart: Chart;
  input_events: InputEvent[];
  client_score: number;
  rate_limited?: boolean;
}

function main(): number {
  const path = process.argv[2];
  if (!path) {
    console.error("pg_acceptance_recompute: an input JSON path is required");
    return 1;
  }
  const input = JSON.parse(readFileSync(path, "utf8")) as Input;
  const result = recompute(input.chart, input.chart.difficulty, input.input_events);
  const d = disposition(result, input.client_score, input.rate_limited ?? false);
  const out = {
    score: result.score,
    accuracy_pct: toAccuracyPct(result.accuracy),
    grade: result.grade,
    max_combo: result.max_combo,
    full_combo: d.full_combo,
    perfect_play: d.perfect_play,
    judgments: result.judgments,
    outcome: d.outcome,
    flagged: d.outcome === "flagged",
    suspicious_reasons: d.suspicious_reasons,
  };
  console.log(JSON.stringify(out));
  return 0;
}

process.exit(main());
