/**
 * WORLD TOUR async-PvP service tests (docs/design/world-tour-meta.md §3.5).
 * Exercises the server-authority stance against a fake store: challenges + coop
 * contributions always come from a SERVER-verified submission, never a
 * client-supplied score/amount, and ownership + song + expiry are enforced.
 */
import { describe, it, expect, beforeEach } from "vitest";
import { createTourService } from "./service.js";
import { COOP_POINTS_BY_GRADE } from "./reward.js";
import type {
  TourStore,
  VerifiedGig,
  ChallengeRow,
  CoopEventRow,
} from "./store.js";

// A minimal in-memory store: only the PvP + lookup methods are real; the board
// methods throw if touched (these tests don't use them).
function makeStore(): TourStore & {
  gigs: Map<string, VerifiedGig>;
  challenges: ChallengeRow[];
  coop: Map<string, CoopEventRow>;
  contributions: Array<{ eventId: string; userId: string; amount: number }>;
} {
  const gigs = new Map<string, VerifiedGig>();
  const challenges: ChallengeRow[] = [];
  const coop = new Map<string, CoopEventRow>();
  const contributions: Array<{ eventId: string; userId: string; amount: number }> = [];
  const nope = () => { throw new Error("not used in these tests"); };
  let seq = 0;
  return {
    gigs, challenges, coop, contributions,
    sync: nope as never, listCities: nope as never, getCity: nope as never,
    getBoard: async () => null,
    getVerifiedGig: async (id) => gigs.get(id) ?? null,
    getChest: nope as never, spendMove: nope as never, resolveGig: nope as never,
    clearHeadliner: nope as never, openChest: nope as never, claimMilestone: nope as never,
    travel: nope as never,
    async postChallenge(p) {
      const id = `ch-${++seq}`;
      challenges.push({
        id, owner_id: p.ownerId, song_id: p.songId, difficulty: p.difficulty,
        city_id: p.cityId, score: p.score, grade: p.grade, submission_id: p.submissionId,
        created_at: new Date().toISOString(), expires_at: p.expiresAt,
      });
      return id;
    },
    async listChallenges(f) {
      let rows = challenges.slice();
      if (f.songId) rows = rows.filter((r) => r.song_id === f.songId);
      return rows.slice(0, f.limit);
    },
    async getChallenge(id) { return challenges.find((c) => c.id === id) ?? null; },
    async recordAttempt(_cid, _uid, score, _grade, _sid) {
      const target = challenges.find((c) => c.id === _cid)!.score;
      return { won: score >= target, target, score };
    },
    async listCoop() { return [...coop.values()]; },
    async contributeCoop(eventId, userId, amount) {
      const ev = coop.get(eventId);
      if (!ev) throw new Error("tour_coop_inactive");
      ev.progress += amount;
      contributions.push({ eventId, userId, amount });
      return { progress: ev.progress, target: ev.target, complete: ev.progress >= ev.target };
    },
  };
}

const GIG = (over: Partial<VerifiedGig> = {}): VerifiedGig => ({
  userId: "u1", songId: "song-1", chartId: "chart-1", grade: "A", score: 900_000,
  difficulty: "hard", ...over,
});

describe("tour PvP — challenges", () => {
  let store: ReturnType<typeof makeStore>;
  let svc: ReturnType<typeof createTourService>;
  beforeEach(() => { store = makeStore(); svc = createTourService(store); });

  it("posts a challenge from the owner's verified score, never the client's", async () => {
    store.gigs.set("sub-1", GIG({ score: 777_000, grade: "B" }));
    const res = await svc.postChallenge("u1", "sub-1");
    expect(res.score).toBe(777_000);      // from the submission
    expect(res.grade).toBe("B");
    expect(store.challenges[0]!.score).toBe(777_000);
  });

  it("refuses to post from someone else's submission", async () => {
    store.gigs.set("sub-1", GIG({ userId: "someone-else" }));
    await expect(svc.postChallenge("u1", "sub-1")).rejects.toThrow(/not your submission/i);
  });

  it("refuses an unknown submission", async () => {
    await expect(svc.postChallenge("u1", "missing")).rejects.toThrow(/no such verified submission/i);
  });
});

describe("tour PvP — ghost-race attempts", () => {
  let store: ReturnType<typeof makeStore>;
  let svc: ReturnType<typeof createTourService>;
  beforeEach(() => { store = makeStore(); svc = createTourService(store); });

  async function seedChallenge(ownerScore: number) {
    store.gigs.set("owner-sub", GIG({ userId: "owner", score: ownerScore }));
    const { id } = await svc.postChallenge("owner", "owner-sub");
    return id;
  }

  it("wins when the player's verified score beats the target", async () => {
    const id = await seedChallenge(500_000);
    store.gigs.set("me-sub", GIG({ userId: "me", score: 600_000, songId: "song-1" }));
    const res = await svc.recordAttempt("me", id, "me-sub");
    expect(res.won).toBe(true);
    expect(res.target).toBe(500_000);
    expect(res.score).toBe(600_000);  // server score, not client-claimed
  });

  it("loses when under the target", async () => {
    const id = await seedChallenge(500_000);
    store.gigs.set("me-sub", GIG({ userId: "me", score: 400_000, songId: "song-1" }));
    expect((await svc.recordAttempt("me", id, "me-sub")).won).toBe(false);
  });

  it("rejects an attempt on a different song than the challenge", async () => {
    const id = await seedChallenge(500_000);
    store.gigs.set("me-sub", GIG({ userId: "me", songId: "other-song" }));
    await expect(svc.recordAttempt("me", id, "me-sub")).rejects.toThrow(/challenge's song/i);
  });

  it("rejects an expired challenge", async () => {
    store.gigs.set("owner-sub", GIG({ userId: "owner" }));
    // expiresInHours 0 → no expiry; craft an already-expired one directly
    const { id } = await svc.postChallenge("owner", "owner-sub");
    store.challenges.find((c) => c.id === id)!.expires_at = new Date(Date.now() - 1000).toISOString();
    store.gigs.set("me-sub", GIG({ userId: "me" }));
    await expect(svc.recordAttempt("me", id, "me-sub")).rejects.toThrow(/expired/i);
  });
});

describe("tour PvP — co-op meter", () => {
  let store: ReturnType<typeof makeStore>;
  let svc: ReturnType<typeof createTourService>;
  beforeEach(() => {
    store = makeStore();
    svc = createTourService(store);
    store.coop.set("winterfest", {
      id: "winterfest", name: "Winterfest", target: 100, progress: 0,
      reward: {}, starts_at: new Date().toISOString(), ends_at: null, active: true,
    });
  });

  it("contributes grade-weighted points from a verified gig, not a client amount", async () => {
    store.gigs.set("sub-1", GIG({ userId: "u1", grade: "S" }));
    const res = await svc.contributeCoop("u1", "winterfest", "sub-1");
    expect(res.progress).toBe(COOP_POINTS_BY_GRADE.S);  // 8, server-decided
    expect(store.contributions[0]!.amount).toBe(COOP_POINTS_BY_GRADE.S);
  });

  it("marks complete once the meter is full", async () => {
    store.coop.get("winterfest")!.progress = 95;
    store.gigs.set("sub-1", GIG({ userId: "u1", grade: "A" })); // +5 → 100
    const res = await svc.contributeCoop("u1", "winterfest", "sub-1");
    expect(res.complete).toBe(true);
  });

  it("refuses to contribute someone else's submission", async () => {
    store.gigs.set("sub-1", GIG({ userId: "other" }));
    await expect(svc.contributeCoop("u1", "winterfest", "sub-1")).rejects.toThrow(/not your submission/i);
  });
});
