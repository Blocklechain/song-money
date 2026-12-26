/**
 * CROSS-LANGUAGE SCORE-PARITY harness, SERVER side (SPEC §16, §23).
 *
 * Runs the CANONICAL server recompute (`services/api/src/modules/scores/
 * recompute.ts` — the one place a ranked score is produced) over each recorded
 * input-event stream in a parity fixture and prints the result as JSON, in the
 * exact line format the Godot harness (apps/game/tests/parity_harness.gd) emits,
 * so `tests/e2e/test_e2e_phase4_parity.py` can assert the two independent
 * implementations agree judgment-for-judgment and point-for-point.
 *
 * Run (via tsx, so no build step is required):
 *   node_modules/.bin/tsx services/api/test/phase4/recompute_runner.ts \
 *       /abs/path/to/tests/fixtures/phase4/parity_cases.json [--name=<case>]
 *
 * Prints one line per case:  PARITY <case_name> <json>
 * then  PARITY_DONE <n>  . Exit code 0 on success.
 */
import { readFileSync } from "node:fs";
import type { Chart, InputEvent } from "@songmoney/contracts";
import { recompute } from "../../src/modules/scores/recompute.js";
import { deriveFlags } from "../../src/modules/scores/submission.js";

interface ParityCase {
  name: string;
  input_events: InputEvent[];
}
interface ParityFixture {
  chart: Chart;
  cases: ParityCase[];
}

function main(): number {
  const args = process.argv.slice(2);
  const path = args.find((a) => !a.startsWith("--"));
  const nameArg = args.find((a) => a.startsWith("--name="));
  const onlyName = nameArg ? nameArg.slice("--name=".length) : "";
  if (!path) {
    console.error("recompute_runner: a fixture path argument is required");
    return 1;
  }

  const fixture = JSON.parse(readFileSync(path, "utf8")) as ParityFixture;
  const chart = fixture.chart;

  let ran = 0;
  for (const c of fixture.cases) {
    if (onlyName && c.name !== onlyName) continue;
    const r = recompute(chart, chart.difficulty, c.input_events);
    const flags = deriveFlags(r.judgments);
    const out = {
      score: r.score,
      accuracy: r.accuracy,
      grade: r.grade,
      max_combo: r.max_combo,
      full_combo: flags.full_combo,
      perfect_play: flags.perfect_play,
      judgments: r.judgments,
    };
    console.log(`PARITY ${c.name} ${JSON.stringify(out)}`);
    ran += 1;
  }
  console.log(`PARITY_DONE ${ran}`);
  return 0;
}

process.exit(main());
