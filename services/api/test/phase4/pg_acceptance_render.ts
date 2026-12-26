/**
 * REAL game-API ranking + public-website render for the real-Postgres Phase-4
 * acceptance e2e (tests/e2e/test_e2e_phase4_leaderboards.py). SPEC §16, §21, §24.
 *
 * Given the VISIBLE, score-desc-ordered rows the Python harness read back from
 * REAL Postgres (the SAME ranking query leaderboards/store.ts::rankableRows
 * issues), this runner applies the CANONICAL `rankPage` (the game-facing
 * leaderboard API's dense 1-based ranking) AND renders the public website table
 * with the production SSR stand-in (website-render.ts). It prints both the
 * game-API entries and the scraped website row for one user, so the e2e can
 * assert the SAME score/rank appears in game AND on the website (the §21
 * Phase-4 acceptance) — using the production ranking + render code, not a Python
 * reimpl.
 *
 * Usage (tsx):
 *   node_modules/.bin/tsx services/api/test/phase4/pg_acceptance_render.ts <input.json>
 * where <input.json> = { scope, rows: RankableRow[], user_id }.
 */
import { readFileSync } from "node:fs";
import type { LeaderboardResponse } from "@songmoney/contracts";
import { rankPage, type RankableRow } from "../../src/modules/leaderboards/query.js";
import { renderLeaderboardPage, scrapeRowForUser } from "./website-render.js";

interface Input {
  scope: string;
  rows: RankableRow[];
  user_id: string;
}

function main(): number {
  const path = process.argv[2];
  if (!path) {
    console.error("pg_acceptance_render: an input JSON path is required");
    return 1;
  }
  const input = JSON.parse(readFileSync(path, "utf8")) as Input;
  const { entries, nextCursor } = rankPage(input.rows, 0, 50);
  const board = {
    scope: input.scope,
    entries,
    total: input.rows.length,
    next_cursor: nextCursor,
  } as unknown as LeaderboardResponse;
  const html = renderLeaderboardPage(board);
  const scraped = scrapeRowForUser(html, input.user_id);
  console.log(JSON.stringify({ entries, scraped }));
  return 0;
}

process.exit(main());
