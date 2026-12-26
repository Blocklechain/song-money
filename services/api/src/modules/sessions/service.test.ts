/**
 * Ranked-session SERVICE tests (SPEC §16, §23). Drive the real orchestration
 * against an in-memory `SessionStore` fake and an injected rate limiter — no DB,
 * no cloud creds. Covers: chart-bound open (the response pins the server-resolved
 * chart identity), stale-version rejection, missing-chart 404, owner-only read,
 * and per-user session-creation rate limiting (429).
 */
import { describe, it, expect, beforeEach } from "vitest";
import { AppError } from "@songmoney/shared";
import type { RankedSessionStart } from "@songmoney/contracts";
import { startRankedSession, getSession } from "./service.js";
import { createInMemoryRateLimiter, type RankedRateLimits } from "./rate-limit.js";
import type { CurrentChart, SessionRow, SessionSeed, SessionStore } from "./store.js";

const USER = "00000000-0000-4000-8000-000000000001";
const OTHER = "00000000-0000-4000-8000-0000000000ff";
const SONG = "11111111-1111-4111-8111-111111111111";
const CHART = "22222222-2222-4222-8222-222222222222";

const current: CurrentChart = {
  chart_id: CHART,
  chart_version: 3,
  content_hash: "a".repeat(64),
  note_count: 100,
  max_score: 1_000_000,
};

const start: RankedSessionStart = { song_id: SONG, difficulty: "hard", chart_version: 3 };

/** A faithful in-memory SessionStore: resolves the current chart + stores rows. */
function makeStore(opts: { chart?: CurrentChart | null } = {}): SessionStore {
  const chart = opts.chart === undefined ? current : opts.chart;
  const rows = new Map<string, SessionRow>();
  let seq = 0;
  return {
    async currentPublishedChart() {
      return chart;
    },
    async chartById(chartId) {
      return chart && chart.chart_id === chartId ? chart : null;
    },
    async insertSession(seed: SessionSeed) {
      const id = `33333333-3333-4333-8333-${String(++seq).padStart(12, "0")}`;
      const row: SessionRow = {
        id,
        user_id: seed.user_id,
        song_id: seed.song_id,
        chart_id: seed.chart_id,
        difficulty: seed.difficulty,
        status: "open",
        started_at: new Date().toISOString(),
        ranked: true,
      };
      rows.set(id, row);
      return row;
    },
    async getSession(sessionId) {
      return rows.get(sessionId) ?? null;
    },
  };
}

/** A generous limiter so rate limiting never interferes except where tested. */
function openLimits(): RankedRateLimits {
  return { session: { limit: 1000, windowMs: 60_000 }, submission: { limit: 1000, windowMs: 60_000 } };
}

let limiter = createInMemoryRateLimiter();
beforeEach(() => {
  limiter = createInMemoryRateLimiter();
});

describe("startRankedSession — binds to the server-resolved chart", () => {
  it("opens a ranked session and echoes the pinned chart identity", async () => {
    const session = await startRankedSession(USER, start, makeStore(), limiter, openLimits());
    expect(session.user_id).toBe(USER);
    expect(session.song_id).toBe(SONG);
    expect(session.chart_id).toBe(CHART);
    expect(session.chart_version).toBe(3);
    expect(session.chart_content_hash).toBe(current.content_hash);
    expect(session.note_count).toBe(100);
    expect(session.max_score).toBe(1_000_000);
    expect(session.ranked).toBe(true);
    expect(session.status).toBe("open");
  });

  it("rejects a stale chart version with 409 (never scored on a version not played)", async () => {
    const stale = { ...start, chart_version: 2 };
    await expect(startRankedSession(USER, stale, makeStore(), limiter, openLimits())).rejects.toMatchObject({
      code: "conflict",
    });
  });

  it("404s when there is no published chart for the song+difficulty", async () => {
    await expect(
      startRankedSession(USER, start, makeStore({ chart: null }), limiter, openLimits()),
    ).rejects.toMatchObject({ code: "not_found" });
  });
});

describe("startRankedSession — per-user rate limiting (SPEC §16)", () => {
  it("rejects with 429 once the configured session limit is exceeded", async () => {
    const limits: RankedRateLimits = {
      session: { limit: 2, windowMs: 60_000 },
      submission: { limit: 1000, windowMs: 60_000 },
    };
    const store = makeStore();
    await startRankedSession(USER, start, store, limiter, limits);
    await startRankedSession(USER, start, store, limiter, limits);
    const blocked = startRankedSession(USER, start, store, limiter, limits);
    await expect(blocked).rejects.toMatchObject({ code: "rate_limited", status: 429 });
  });

  it("limits are per-user — a second user is unaffected", async () => {
    const limits: RankedRateLimits = {
      session: { limit: 1, windowMs: 60_000 },
      submission: { limit: 1000, windowMs: 60_000 },
    };
    const store = makeStore();
    await startRankedSession(USER, start, store, limiter, limits);
    await expect(startRankedSession(USER, start, store, limiter, limits)).rejects.toMatchObject({
      code: "rate_limited",
    });
    // A different user still gets their first session.
    await expect(startRankedSession(OTHER, start, store, limiter, limits)).resolves.toMatchObject({
      user_id: OTHER,
    });
  });
});

describe("getSession — owner-only read", () => {
  it("returns the caller's own session bound to its pinned chart", async () => {
    const store = makeStore();
    const opened = await startRankedSession(USER, start, store, limiter, openLimits());
    const read = await getSession(USER, opened.session_id, store);
    expect(read.session_id).toBe(opened.session_id);
    expect(read.chart_id).toBe(CHART);
  });

  it("forbids reading another user's session", async () => {
    const store = makeStore();
    const opened = await startRankedSession(USER, start, store, limiter, openLimits());
    await expect(getSession(OTHER, opened.session_id, store)).rejects.toMatchObject({ code: "forbidden" });
  });

  it("404s an unknown session", async () => {
    await expect(getSession(USER, CHART, makeStore())).rejects.toBeInstanceOf(AppError);
  });
});
