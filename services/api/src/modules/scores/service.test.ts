/**
 * Score-submission SERVICE tests (SPEC §16, §23) — the integrity core wired end
 * to end against a faithful in-memory `ScoreStore` fake (no DB, no cloud creds).
 *
 * The fake reproduces the DB guarantees the real `submit_score` RPC owns: one
 * submission per session (dedupe), a best-per-(chart,user) leaderboard upsert,
 * and a 1-based chart rank. Covers the task's required behaviours:
 *   - the stored / ranked score is ALWAYS the server recompute, never the client
 *     claim (a tampered client score is overridden AND flagged);
 *   - duplicate submission is idempotent (the recorded result is returned, no
 *     second commit);
 *   - impossible-timing input is flagged (recorded, hidden);
 *   - an over-limit submission is flagged `rate_limited` (recorded, not dropped);
 *   - best-score upsert + personal-best + rank for an accepted play;
 *   - shareable result hides a flagged submission.
 */
import { describe, it, expect } from "vitest";
import type {
  Chart,
  ChartNote,
  InputEvent,
  ClientReportedScore,
  ProgressionAwardEvent,
  ProgressionAwardResult,
  ScoreSubmission,
} from "@songmoney/contracts";
import { submitScore, getShareableResult } from "./service.js";
import { createInMemoryRateLimiter, type RankedRateLimits } from "../sessions/rate-limit.js";
import type {
  CommitInput,
  CommittedSubmission,
  ExistingSubmission,
  ScoreStore,
  ShareableRow,
  SubmissionSession,
} from "./store.js";

const USER_A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const USER_B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const SONG = "22222222-2222-4222-8222-222222222222";
const CHART = "33333333-3333-4333-8333-333333333333";
const HASH = "a".repeat(64);

/** A 4-note chart (one per lane) — a perfect play earns exactly max_score. */
function chart(): Chart {
  const notes: ChartNote[] = [
    { t_ms: 1000, lane: 0, kind: "tap" },
    { t_ms: 2000, lane: 1, kind: "tap" },
    { t_ms: 3000, lane: 2, kind: "tap" },
    { t_ms: 4000, lane: 3, kind: "tap" },
  ];
  return {
    chart_id: CHART,
    song_id: SONG,
    difficulty: "hard",
    algorithm_version: "1.0.0",
    chart_version: 1,
    audio_duration_ms: 60_000,
    offset_ms: 0,
    lanes: 4,
    notes,
    max_score: 1_000_000,
    note_count: 4,
    content_hash: HASH,
  };
}

const perfectTaps: InputEvent[] = [
  { lane: 0, t_ms: 1000 },
  { lane: 1, t_ms: 2000 },
  { lane: 2, t_ms: 3000 },
  { lane: 3, t_ms: 4000 },
];
/** Only the first two notes hit → a lower, non-full-combo score. */
const halfTaps: InputEvent[] = [
  { lane: 0, t_ms: 1000 },
  { lane: 1, t_ms: 2000 },
];

function client(overrides: Partial<ClientReportedScore> = {}): ClientReportedScore {
  return {
    score: 1_000_000,
    accuracy: 1,
    max_combo: 4,
    grade: "S",
    full_combo: true,
    perfect_play: true,
    ...overrides,
  };
}

interface StoredSubmission extends ExistingSubmission {
  session_id: string;
  user_id: string;
  song_id: string;
  chart_id: string;
}

/** An in-memory ScoreStore that enforces the real competitive-write guarantees. */
class FakeScoreStore implements ScoreStore {
  readonly sessions = new Map<string, SubmissionSession>();
  readonly bySession = new Map<string, StoredSubmission>();
  readonly byId = new Map<string, StoredSubmission>();
  readonly entries = new Map<string, { chart_id: string; user_id: string; best_score: number; best_submission_id: string }>();
  private seq = 0;

  seedSession(id: string, userId: string): void {
    this.sessions.set(id, {
      id,
      user_id: userId,
      song_id: SONG,
      chart_id: CHART,
      difficulty: "hard",
      status: "open",
    });
  }

  async getSession(sessionId: string): Promise<SubmissionSession | null> {
    return this.sessions.get(sessionId) ?? null;
  }

  async loadChart(): Promise<Chart> {
    return chart();
  }

  // The song's artist, for the progression award event (SPEC §9/§16). Null by
  // default so the integrity tests below never trigger an award (they assert the
  // scoring/dedupe/flagging contract only); the dedicated award-wiring test sets
  // a real artist id to exercise the hook.
  songArtistId: string | null = null;
  async loadSongArtist(): Promise<string | null> {
    return this.songArtistId;
  }

  async existingSubmission(sessionId: string): Promise<ExistingSubmission | null> {
    return this.bySession.get(sessionId) ?? null;
  }

  async commitSubmission(input: CommitInput): Promise<CommittedSubmission> {
    const s = input.session;
    const id = `44444444-4444-4444-8444-${String(++this.seq).padStart(12, "0")}`;
    const created_at = new Date().toISOString();
    const stored: StoredSubmission = {
      id,
      session_id: s.id,
      user_id: s.user_id,
      song_id: s.song_id,
      chart_id: s.chart_id,
      score: input.score,
      accuracy_pct: input.accuracy_pct,
      grade: input.grade,
      max_combo: input.max_combo,
      full_combo: input.full_combo,
      perfect_play: input.perfect_play,
      judgment_counts: input.judgment_counts,
      flagged: input.flagged,
      created_at,
    };
    // Dedupe backstop: UNIQUE(session_id).
    if (this.bySession.has(s.id)) throw new Error("duplicate submission for session (UNIQUE session_id)");
    this.bySession.set(s.id, stored);
    this.byId.set(id, stored);
    const session = this.sessions.get(s.id);
    if (session) session.status = "submitted";

    // Only a non-flagged result improves a ranking row (flagged scores are
    // recorded but never ranked).
    let personal_best = false;
    let rank: number | null = null;
    if (!input.flagged) {
      const key = `${s.chart_id}:${s.user_id}`;
      const prev = this.entries.get(key);
      if (!prev || input.score > prev.best_score) {
        this.entries.set(key, {
          chart_id: s.chart_id,
          user_id: s.user_id,
          best_score: input.score,
          best_submission_id: id,
        });
        personal_best = true;
      }
      const myBest = this.entries.get(key)!.best_score;
      const chartEntries = [...this.entries.values()].filter((e) => e.chart_id === s.chart_id);
      rank = 1 + chartEntries.filter((e) => e.best_score > myBest).length;
    }
    return { submission_id: id, created_at, rank, personal_best };
  }

  async getShareable(submissionId: string): Promise<ShareableRow | null> {
    const s = this.byId.get(submissionId);
    if (!s) return null;
    return {
      submission_id: s.id,
      song_id: s.song_id,
      song_title: "Test Song",
      artist_name: "Test Artist",
      difficulty: "hard",
      chart_version: 1,
      user_handle: "player",
      score: s.score,
      accuracy_pct: s.accuracy_pct,
      grade: s.grade,
      max_combo: s.max_combo,
      full_combo: s.full_combo,
      perfect_play: s.perfect_play,
      flagged: s.flagged,
      achieved_at: s.created_at,
    };
  }
}

const openLimits: RankedRateLimits = {
  session: { limit: 1000, windowMs: 60_000 },
  submission: { limit: 1000, windowMs: 60_000 },
};

function sub(sessionId: string, input_events: InputEvent[], c: ClientReportedScore): ScoreSubmission {
  return { session_id: sessionId, input_events, client_reported: c };
}

const SESSION_1 = "11111111-1111-4111-8111-000000000001";
const SESSION_2 = "11111111-1111-4111-8111-000000000002";

describe("submitScore — server recompute is authoritative (SPEC §16)", () => {
  it("overrides a tampered client score AND flags the mismatch; stores the recompute", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    const limiter = createInMemoryRateLimiter();
    // Client claims a huge score on what is actually a 2-of-4 play.
    const res = await submitScore(USER_A, sub(SESSION_1, halfTaps, client({ score: 999_999 })), store, limiter, openLimits);
    expect(res.outcome).toBe("flagged");
    expect(res.suspicious_reasons).toContain("score_mismatch");
    // The ranked score is the recompute, NOT the client claim.
    expect(res.score).toBeLessThan(999_999);
    expect(res.rank).toBeNull();
    const stored = store.bySession.get(SESSION_1)!;
    expect(stored.score).toBe(res.score);
    expect(stored.flagged).toBe(true);
    // A flagged submission never becomes a ranking entry.
    expect(store.entries.size).toBe(0);
  });

  it("accepts a clean perfect play and records it as the authoritative result", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    const res = await submitScore(USER_A, sub(SESSION_1, perfectTaps, client()), store, createInMemoryRateLimiter(), openLimits);
    expect(res.outcome).toBe("accepted");
    expect(res.score).toBe(1_000_000);
    expect(res.grade).toBe("S");
    expect(res.full_combo).toBe(true);
    expect(res.perfect_play).toBe(true);
    expect(res.personal_best).toBe(true);
    expect(res.rank).toBe(1);
  });
});

describe("submitScore — duplicate-submission prevention (dedupe)", () => {
  it("returns the already-recorded result on a re-POST and never commits twice", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    const first = await submitScore(USER_A, sub(SESSION_1, perfectTaps, client()), store, createInMemoryRateLimiter(), openLimits);
    const again = await submitScore(USER_A, sub(SESSION_1, perfectTaps, client()), store, createInMemoryRateLimiter(), openLimits);
    expect(again.submission_id).toBe(first.submission_id);
    expect(again.score).toBe(first.score);
    expect(store.byId.size).toBe(1); // exactly one committed submission
  });

  it("409s a non-open session that has no submission", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    store.sessions.get(SESSION_1)!.status = "invalid";
    await expect(
      submitScore(USER_A, sub(SESSION_1, perfectTaps, client()), store, createInMemoryRateLimiter(), openLimits),
    ).rejects.toMatchObject({ code: "conflict" });
  });

  it("forbids submitting another user's session", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    await expect(
      submitScore(USER_B, sub(SESSION_1, perfectTaps, client()), store, createInMemoryRateLimiter(), openLimits),
    ).rejects.toMatchObject({ code: "forbidden" });
  });
});

describe("submitScore — impossible-timing detection (SPEC §16)", () => {
  it("flags input that lands past the song end tolerance (recorded, hidden)", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    const cheated: InputEvent[] = [{ lane: 0, t_ms: 10_000_000 }];
    const res = await submitScore(
      USER_A,
      sub(SESSION_1, cheated, client({ score: 0, accuracy: 0, grade: "D", full_combo: false, perfect_play: false, max_combo: 0 })),
      store,
      createInMemoryRateLimiter(),
      openLimits,
    );
    expect(res.outcome).toBe("flagged");
    expect(res.suspicious_reasons).toContain("input_out_of_bounds");
    expect(store.bySession.get(SESSION_1)!.flagged).toBe(true);
  });
});

describe("submitScore — rate limiting (SPEC §16)", () => {
  it("records an over-limit submission flagged rate_limited rather than dropping it", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    store.seedSession(SESSION_2, USER_A);
    const limiter = createInMemoryRateLimiter();
    const tight: RankedRateLimits = {
      session: { limit: 1000, windowMs: 60_000 },
      submission: { limit: 1, windowMs: 60_000 },
    };
    const first = await submitScore(USER_A, sub(SESSION_1, perfectTaps, client()), store, limiter, tight);
    expect(first.outcome).toBe("accepted");
    // The second new submission is over the per-user limit.
    const second = await submitScore(USER_A, sub(SESSION_2, perfectTaps, client()), store, limiter, tight);
    expect(second.outcome).toBe("flagged");
    expect(second.suspicious_reasons).toContain("rate_limited");
    // Still recorded (not dropped) and never ranked.
    expect(store.bySession.get(SESSION_2)!.flagged).toBe(true);
    expect(store.bySession.get(SESSION_2)!.score).toBe(1_000_000);
  });
});

describe("submitScore — best-score upsert + rank (SPEC §16)", () => {
  it("keeps the best per (chart,user) and ranks accepted entries", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    store.seedSession(SESSION_2, USER_B);
    // A perfect play (rank 1), then B's weaker play (rank 2).
    const a = await submitScore(USER_A, sub(SESSION_1, perfectTaps, client()), store, createInMemoryRateLimiter(), openLimits);
    // halfTaps recomputes to 475000 (2/4 notes, run [2]); the client must report
    // the same value to stay accepted (a divergence is a score_mismatch flag).
    const b = await submitScore(
      USER_B,
      sub(SESSION_2, halfTaps, client({ score: 475_000, accuracy: 0.5, grade: "D", full_combo: false, perfect_play: false, max_combo: 2 })),
      store,
      createInMemoryRateLimiter(),
      openLimits,
    );
    expect(a.rank).toBe(1);
    expect(a.personal_best).toBe(true);
    expect(b.rank).toBe(2);
    expect(b.personal_best).toBe(true);
    expect(b.score).toBeLessThan(a.score);
    // One best entry per user on this chart.
    expect(store.entries.size).toBe(2);
    expect(store.entries.get(`${CHART}:${USER_A}`)!.best_score).toBe(1_000_000);
  });
});

describe("submitScore — progression award hook is wired (SPEC §9/§16, seam 1)", () => {
  const ARTIST = "99999999-9999-4999-8999-999999999999";
  // A sentinel award result the fake hook returns; the service must surface it.
  const sentinelAward = { submission_id: "x", duplicate: false, xp_awarded: 1234 } as unknown as ProgressionAwardResult;

  it("fires the award ONCE for an accepted submission and returns the server award", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    store.songArtistId = ARTIST;
    const calls: ProgressionAwardEvent[] = [];
    const award = async (event: ProgressionAwardEvent) => {
      calls.push(event);
      return sentinelAward;
    };
    const res = await submitScore(
      USER_A, sub(SESSION_1, perfectTaps, client()), store, createInMemoryRateLimiter(), openLimits, award,
    );
    expect(res.outcome).toBe("accepted");
    // The real server award is surfaced for the client to animate.
    expect(res.progression_award).toBe(sentinelAward);
    // Fired exactly once, with the AUTHORITATIVE recompute values (never client).
    expect(calls).toHaveLength(1);
    const ev = calls[0]!;
    expect(ev.submission_id).toBe(res.submission_id);
    expect(ev.user_id).toBe(USER_A);
    expect(ev.artist_id).toBe(ARTIST);
    expect(ev.score).toBe(res.score); // recompute, not client claim
    expect(ev.max_score).toBe(1_000_000);
    expect(ev.chart_version).toBe(1);
    expect(ev.personal_best).toBe(res.personal_best);
  });

  it("does NOT award a flagged submission (client shows nothing)", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    store.songArtistId = ARTIST;
    let fired = false;
    const award = async () => {
      fired = true;
      return sentinelAward;
    };
    // A tampered client score → flagged.
    const res = await submitScore(
      USER_A, sub(SESSION_1, halfTaps, client({ score: 999_999 })), store, createInMemoryRateLimiter(), openLimits, award,
    );
    expect(res.outcome).toBe("flagged");
    expect(fired).toBe(false);
    expect(res.progression_award).toBeUndefined();
  });

  it("a committed score survives an award failure (score never lost)", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    store.songArtistId = ARTIST;
    const award = async () => {
      throw new Error("award backend down");
    };
    const res = await submitScore(
      USER_A, sub(SESSION_1, perfectTaps, client()), store, createInMemoryRateLimiter(), openLimits, award,
    );
    // The score is committed and returned; only the award is absent.
    expect(res.outcome).toBe("accepted");
    expect(res.score).toBe(1_000_000);
    expect(store.bySession.get(SESSION_1)!.score).toBe(1_000_000);
    expect(res.progression_award).toBeUndefined();
  });

  it("skips the award when the song has no artist (score still stands)", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    store.songArtistId = null;
    let fired = false;
    const award = async () => {
      fired = true;
      return sentinelAward;
    };
    const res = await submitScore(
      USER_A, sub(SESSION_1, perfectTaps, client()), store, createInMemoryRateLimiter(), openLimits, award,
    );
    expect(res.outcome).toBe("accepted");
    expect(fired).toBe(false);
    expect(res.progression_award).toBeUndefined();
  });
});

describe("getShareableResult — flagged results are hidden (SPEC §16)", () => {
  it("returns an accepted result and 404s a flagged one", async () => {
    const store = new FakeScoreStore();
    store.seedSession(SESSION_1, USER_A);
    store.seedSession(SESSION_2, USER_A);
    const accepted = await submitScore(USER_A, sub(SESSION_1, perfectTaps, client()), store, createInMemoryRateLimiter(), openLimits);
    const flagged = await submitScore(USER_A, sub(SESSION_2, halfTaps, client({ score: 999_999 })), store, createInMemoryRateLimiter(), openLimits);

    const card = await getShareableResult(accepted.submission_id, store);
    expect(card.score).toBe(1_000_000);
    expect(card.share_path).toBe(`/r/${accepted.submission_id}`);

    await expect(getShareableResult(flagged.submission_id, store)).rejects.toMatchObject({ code: "not_found" });
  });
});
