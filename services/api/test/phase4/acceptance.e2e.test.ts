/**
 * PHASE-4 ACCEPTANCE (Leaderboards) — game ↔ website consistency + anti-abuse.
 * SPEC §16 (Competitive Integrity), §21 (Phase-4 acceptance), §23.
 *
 * Drives the REAL service orchestration + REAL pure logic end-to-end over the
 * in-memory store doubles (inmemory-stores.ts), which faithfully mirror the
 * `submit_score` RPC contract (docs/LEADERBOARDS.md §8 rootLevelNeed #1). No
 * mocks of the scoring, ranking, disposition, or visibility logic — only the DB
 * IO adapter is in-memory (SPEC §24 "clearly-labeled development adapter").
 *
 * The canonical score (681111 for the mixed case) is the SAME number the
 * cross-language parity harness verifies independently in Godot and the server
 * recompute (tests/e2e/test_e2e_phase4_parity.py), so the value that lands on the
 * leaderboard here is a parity-verified ranked score.
 *
 * (1) Full loop: open a ranked session → submit a recorded input-event stream →
 *     the server recompute stores a leaderboard_entry → read it back via the
 *     game-facing leaderboard API AND render it on the public website → the SAME
 *     score/rank appears in both (the §21 acceptance).
 * (2) Anti-abuse: a tampered client_reported score is overridden by the server
 *     recompute (and flagged); a duplicate submission is not double-counted; an
 *     impossible-timing stream is flagged and never appears ranked.
 * (3) Moderation visibility: flag hides an entry from every ranking + its
 *     shareable card; unflag restores it.
 */
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { beforeEach, describe, expect, it } from "vitest";
import type { Chart, ClientReportedScore, InputEvent, LeaderboardQuery } from "@songmoney/contracts";
import { startRankedSession } from "../../src/modules/sessions/service.js";
import { submitScore, getShareableResult } from "../../src/modules/scores/service.js";
import { getLeaderboard, getPlayerProfile } from "../../src/modules/leaderboards/service.js";
import { moderateEntry } from "../../src/modules/leaderboards/moderation.js";
import {
  InMemoryDb,
  inMemorySessionStore,
  inMemoryScoreStore,
  inMemoryLeaderboardStore,
} from "./inmemory-stores.js";
import { renderLeaderboardPage, renderShareCard, scrapeRowForUser } from "./website-render.js";

// --- canonical fixture (shared with the cross-language parity harness) -------
const HERE = path.dirname(fileURLToPath(import.meta.url));
const FIXTURE = path.resolve(HERE, "../../../../tests/fixtures/phase4/parity_cases.json");
interface Expected {
  score: number;
  accuracy: number;
  grade: "S" | "A" | "B" | "C" | "D";
  max_combo: number;
  full_combo: boolean;
  perfect_play: boolean;
  judgments: { perfect: number; great: number; good: number; miss: number };
}
interface ParityCase {
  name: string;
  input_events: InputEvent[];
  expected: Expected;
}
const fixture = JSON.parse(readFileSync(FIXTURE, "utf8")) as { chart: Chart; cases: ParityCase[] };
const CHART = fixture.chart;
const caseByName = (n: string): ParityCase => {
  const c = fixture.cases.find((x) => x.name === n);
  if (!c) throw new Error(`fixture case ${n} missing`);
  return c;
};
const MIXED = caseByName("mixed_perfect_great_good_miss"); // 681111 / C
const FULL = caseByName("all_perfect_full_combo"); // 1000000 / S

/** An HONEST client summary (matches the server recompute → no mismatch flag). */
function honestClient(e: Expected): ClientReportedScore {
  return {
    score: e.score,
    accuracy: e.accuracy,
    max_combo: e.max_combo,
    grade: e.grade,
    full_combo: e.full_combo,
    perfect_play: e.perfect_play,
    judgment_counts: e.judgments,
  };
}

const SONG_ID = CHART.song_id;
const DIFFICULTY = CHART.difficulty;
const PLAYER_A = "aaaa1111-0000-4000-8000-000000000001";
const PLAYER_B = "bbbb2222-0000-4000-8000-000000000002";

function difficultyQuery(songId = SONG_ID): LeaderboardQuery {
  return { scope: "difficulty", song_id: songId, difficulty: DIFFICULTY, limit: 50 } as LeaderboardQuery;
}

function seedDb(): InMemoryDb {
  const db = new InMemoryDb();
  db.addSong({ id: SONG_ID, title: "Neon Pulse", status: "published", artist_name: "DJ Synth", artist_suspended: false });
  db.addChart(CHART, true);
  db.addProfile({ id: PLAYER_A, username: "ava", username_display: "Ava", created_at: db.now() });
  db.addProfile({ id: PLAYER_B, username: "bo", username_display: "Bo", created_at: db.now() });
  return db;
}

/** Open a session + submit a stream for a player (the whole client→server path). */
async function playAndSubmit(
  db: InMemoryDb,
  userId: string,
  events: InputEvent[],
  client: ClientReportedScore,
) {
  const sessions = inMemorySessionStore(db);
  const scores = inMemoryScoreStore(db);
  const session = await startRankedSession(
    userId,
    { song_id: SONG_ID, difficulty: DIFFICULTY, chart_version: CHART.chart_version },
    sessions,
  );
  const result = await submitScore(
    userId,
    { session_id: session.session_id, input_events: events, client_reported: client },
    scores,
  );
  return { session, result };
}

describe("Phase 4 acceptance — ranked session → recompute → leaderboard → website", () => {
  let db: InMemoryDb;
  beforeEach(() => {
    db = seedDb();
  });

  it("stores a leaderboard_entry from the server recompute and shows the SAME score/rank in game + website", async () => {
    const { session, result } = await playAndSubmit(db, PLAYER_A, MIXED.input_events, honestClient(MIXED.expected));

    // The ranked score is the SERVER recompute (parity-verified 681111), accepted.
    expect(result.outcome).toBe("accepted");
    expect(result.score).toBe(MIXED.expected.score);
    expect(result.grade).toBe(MIXED.expected.grade);
    expect(result.suspicious_reasons).toEqual([]);
    expect(result.rank).toBe(1);
    expect(result.personal_best).toBe(true);

    // A leaderboard_entry was actually persisted for this user+chart.
    const entry = db.entries.find((e) => e.user_id === PLAYER_A && e.chart_id === CHART.chart_id);
    expect(entry).toBeDefined();
    expect(entry!.best_score).toBe(MIXED.expected.score);

    // The session was flipped to submitted (one allowed submission).
    expect(db.sessions.get(session.session_id)!.status).toBe("submitted");

    // Read back via the GAME-FACING leaderboard API.
    const board = await getLeaderboard(difficultyQuery(), null, inMemoryLeaderboardStore(db));
    const gameRow = board.entries.find((e) => e.user_id === PLAYER_A)!;
    expect(gameRow.rank).toBe(1);
    expect(gameRow.score).toBe(MIXED.expected.score);
    expect(gameRow.grade).toBe(MIXED.expected.grade);

    // Render it on the PUBLIC WEBSITE (SSR of the same API response).
    const html = renderLeaderboardPage(board);
    const siteRow = scrapeRowForUser(html, PLAYER_A)!;
    expect(siteRow).not.toBeNull();

    // THE §21 acceptance: identical score + rank in game and on the website.
    expect(siteRow.rank).toBe(gameRow.rank);
    expect(siteRow.score).toBe(gameRow.score);
    expect(siteRow.grade).toBe(gameRow.grade);

    // Shareable result (public /r/:id) carries the same authoritative score.
    const share = await getShareableResult(result.submission_id, inMemoryScoreStore(db));
    expect(share.score).toBe(MIXED.expected.score);
    expect(renderShareCard(share)).toContain(String(MIXED.expected.score));
  });

  it("ranks two players consistently across the game API and the website", async () => {
    await playAndSubmit(db, PLAYER_A, MIXED.input_events, honestClient(MIXED.expected)); // 681111
    const b = await playAndSubmit(db, PLAYER_B, FULL.input_events, honestClient(FULL.expected)); // 1000000
    expect(b.result.rank).toBe(1); // Bo's flawless run tops the board.

    const board = await getLeaderboard(difficultyQuery(), null, inMemoryLeaderboardStore(db));
    const html = renderLeaderboardPage(board);

    const aGame = board.entries.find((e) => e.user_id === PLAYER_A)!;
    const bGame = board.entries.find((e) => e.user_id === PLAYER_B)!;
    expect([bGame.rank, aGame.rank]).toEqual([1, 2]);
    expect(bGame.score).toBeGreaterThan(aGame.score);

    for (const row of [aGame, bGame]) {
      const site = scrapeRowForUser(html, row.user_id)!;
      expect(site.rank).toBe(row.rank);
      expect(site.score).toBe(row.score);
    }
  });

  it("reflects the ranked entry on the player's public profile", async () => {
    await playAndSubmit(db, PLAYER_A, MIXED.input_events, honestClient(MIXED.expected));
    const profile = await getPlayerProfile("ava", null, inMemoryLeaderboardStore(db));
    expect(profile.handle).toBe("Ava");
    expect(profile.stats.ranked_submissions).toBe(1);
    expect(profile.best_entries).toHaveLength(1);
    expect(profile.best_entries[0]!.score).toBe(MIXED.expected.score);
    expect(profile.best_entries[0]!.grade).toBe(MIXED.expected.grade);
  });
});

describe("Phase 4 anti-abuse — the client score is never trusted for ranking", () => {
  let db: InMemoryDb;
  beforeEach(() => {
    db = seedDb();
  });

  it("overrides a tampered client_reported score with the server recompute and flags it (hidden from ranking)", async () => {
    // Client CLAIMS a near-max score; the real stream only earns 681111.
    const tampered: ClientReportedScore = { ...honestClient(MIXED.expected), score: 999_999, grade: "S" };
    const { result } = await playAndSubmit(db, PLAYER_A, MIXED.input_events, tampered);

    // The stored/returned score is the SERVER recompute, not the client's claim.
    expect(result.score).toBe(MIXED.expected.score); // 681111, overridden
    expect(result.score).not.toBe(999_999);
    // The divergence is caught and the submission is flagged.
    expect(result.outcome).toBe("flagged");
    expect(result.suspicious_reasons).toContain("score_mismatch");
    expect(result.rank).toBeNull();

    // A flagged submission never appears on any ranking (moderation visibility).
    const board = await getLeaderboard(difficultyQuery(), null, inMemoryLeaderboardStore(db));
    expect(board.entries.find((e) => e.user_id === PLAYER_A)).toBeUndefined();
    // And it is not shareable (public card 404s).
    await expect(getShareableResult(result.submission_id, inMemoryScoreStore(db))).rejects.toThrow();
  });

  it("does not double-count a duplicate submission (idempotent) and the DB backstop rejects a re-commit", async () => {
    const sessions = inMemorySessionStore(db);
    const scores = inMemoryScoreStore(db);
    const session = await startRankedSession(
      PLAYER_A,
      { song_id: SONG_ID, difficulty: DIFFICULTY, chart_version: CHART.chart_version },
      sessions,
    );
    const body = { session_id: session.session_id, input_events: MIXED.input_events, client_reported: honestClient(MIXED.expected) };

    const first = await submitScore(PLAYER_A, body, scores);
    const submissionsAfterFirst = db.submissions.size;
    const entriesAfterFirst = db.entries.length;

    // Re-POST the same session: returns the already-recorded result, no re-count.
    const second = await submitScore(PLAYER_A, body, scores);
    expect(second.submission_id).toBe(first.submission_id);
    expect(db.submissions.size).toBe(submissionsAfterFirst);
    expect(db.entries.length).toBe(entriesAfterFirst);

    // The UNIQUE(session_id) DB backstop rejects a direct second commit.
    await expect(
      scores.commitSubmission({
        session: { id: session.session_id, user_id: PLAYER_A, song_id: SONG_ID, chart_id: CHART.chart_id, difficulty: DIFFICULTY, status: "submitted" },
        score: 1, accuracy_pct: 1, grade: "D", max_combo: 0, full_combo: false, perfect_play: false,
        judgment_counts: { perfect: 0, great: 0, good: 0, miss: 6 }, flagged: false,
      }),
    ).rejects.toThrow();
  });

  it("flags an impossible-timing stream and keeps it off the leaderboard", async () => {
    // Two taps in the SAME lane 5 ms apart — physically impossible (superhuman).
    const impossible: InputEvent[] = [
      { lane: 0, t_ms: 500 },
      { lane: 0, t_ms: 505 },
      { lane: 1, t_ms: 1000 },
    ];
    const { result } = await playAndSubmit(db, PLAYER_A, impossible, honestClient(MIXED.expected));
    expect(result.outcome).toBe("flagged");
    expect(result.suspicious_reasons).toContain("superhuman_tap_rate");
    expect(result.rank).toBeNull();

    const board = await getLeaderboard(difficultyQuery(), null, inMemoryLeaderboardStore(db));
    expect(board.entries.find((e) => e.user_id === PLAYER_A)).toBeUndefined();
  });

  it("flags an out-of-bounds tap stream (impossible timing)", async () => {
    const outOfBounds: InputEvent[] = [{ lane: 0, t_ms: -5000 }, { lane: 1, t_ms: 1000 }];
    const { result } = await playAndSubmit(db, PLAYER_A, outOfBounds, honestClient(MIXED.expected));
    expect(result.outcome).toBe("flagged");
    expect(result.suspicious_reasons).toContain("input_out_of_bounds");
    expect(result.rank).toBeNull();
  });
});

describe("Phase 4 moderation — flagged/removed entries vanish from every ranking", () => {
  let db: InMemoryDb;
  const ADMIN = "0000admin-0000-4000-8000-00000000000a";
  beforeEach(() => {
    db = seedDb();
  });

  it("hides an entry on flag/remove and restores it on unflag/restore", async () => {
    const { result } = await playAndSubmit(db, PLAYER_A, MIXED.input_events, honestClient(MIXED.expected));
    const store = inMemoryLeaderboardStore(db);

    // Visible to start.
    let board = await getLeaderboard(difficultyQuery(), null, store);
    expect(board.entries.find((e) => e.user_id === PLAYER_A)).toBeDefined();

    // Admin removes it → hidden from the ranking AND its shareable card.
    const removed = await moderateEntry(store, ADMIN, result.submission_id, "remove");
    expect(removed.flagged).toBe(true);
    expect(removed.visible).toBe(false);
    board = await getLeaderboard(difficultyQuery(), null, store);
    expect(board.entries.find((e) => e.user_id === PLAYER_A)).toBeUndefined();
    await expect(getShareableResult(result.submission_id, inMemoryScoreStore(db))).rejects.toThrow();

    // Admin restores it → visible again.
    const restored = await moderateEntry(store, ADMIN, result.submission_id, "restore");
    expect(restored.visible).toBe(true);
    board = await getLeaderboard(difficultyQuery(), null, store);
    expect(board.entries.find((e) => e.user_id === PLAYER_A)).toBeDefined();
  });
});
