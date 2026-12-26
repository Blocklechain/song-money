/**
 * Minimal SERVER-RENDER of the public leaderboard surface, for the acceptance
 * e2e (SPEC §21 Phase-4: "valid scores appear consistently in game and on the
 * website"; §2C read-only leaderboard website).
 *
 * The real public website is `apps/leaderboards` (Next.js, server-rendered) and
 * is owned by the public-leaderboards build agent (docs/LEADERBOARDS.md §8
 * rootLevelNeed #5). Until that app lands, this is a faithful, dependency-free
 * stand-in for its SSR step: it renders the SAME `LeaderboardResponse` /
 * `ShareableResult` the game-facing API returns into HTML, so the acceptance
 * test can assert the website shows byte-identical score/rank to the game. It is
 * a clearly-labeled test render of the public API response, NOT a substitute for
 * the production Next.js pages (SPEC §24).
 */
import type { LeaderboardResponse, ShareableResult } from "@songmoney/contracts";

function esc(s: string | number): string {
  return String(s).replace(/[&<>"']/g, (ch) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[ch]!,
  );
}

/** Render the ranked board (what a player sees on the public website table). */
export function renderLeaderboardPage(board: LeaderboardResponse): string {
  const rows = board.entries
    .map(
      (e) =>
        `<tr data-user="${esc(e.user_id)}">` +
        `<td class="rank">${esc(e.rank)}</td>` +
        `<td class="handle">${esc(e.handle)}</td>` +
        `<td class="score">${esc(e.score)}</td>` +
        `<td class="grade">${esc(e.grade)}</td>` +
        `<td class="accuracy">${esc((e.accuracy * 100).toFixed(2))}%</td>` +
        `</tr>`,
    )
    .join("");
  return (
    `<main class="leaderboard" data-scope="${esc(board.scope)}" data-total="${esc(board.total ?? 0)}">` +
    `<table><thead><tr><th>#</th><th>Player</th><th>Score</th><th>Grade</th><th>Acc</th></tr></thead>` +
    `<tbody>${rows}</tbody></table></main>`
  );
}

/** Render a shareable result card (the public /r/:id page). */
export function renderShareCard(result: ShareableResult): string {
  return (
    `<article class="share-card" data-submission="${esc(result.submission_id)}">` +
    `<h1>${esc(result.song_title)}</h1>` +
    `<p class="artist">${esc(result.artist_name)}</p>` +
    `<p class="handle">${esc(result.user_handle)}</p>` +
    `<p class="score">${esc(result.score)}</p>` +
    `<p class="grade">${esc(result.grade)}</p>` +
    `<p class="difficulty">${esc(result.difficulty)}</p>` +
    `</article>`
  );
}

/** Extract one player's rendered row cells from the page HTML (test assertion). */
export function scrapeRowForUser(
  html: string,
  userId: string,
): { rank: number; score: number; grade: string } | null {
  const re = new RegExp(`<tr data-user="${userId}">(.*?)</tr>`);
  const m = re.exec(html);
  if (!m) return null;
  const cell = (cls: string) => {
    const cm = new RegExp(`<td class="${cls}">([^<]*)</td>`).exec(m[1]!);
    return cm ? cm[1]! : "";
  };
  return {
    rank: Number.parseInt(cell("rank"), 10),
    score: Number.parseInt(cell("score"), 10),
    grade: cell("grade"),
  };
}
