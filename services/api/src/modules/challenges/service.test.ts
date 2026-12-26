/**
 * CHALLENGES read-service tests (SPEC §9, §23). Locks the server-time read
 * contract: the active daily + weekly challenges are chosen deterministically
 * from SERVER time (auto activate/expire — a new window yields a new instance),
 * `server_time` is echoed so clients never trust their own clock, anonymous
 * callers get zeroed progress with no store read, and an authenticated caller's
 * progress/status come ONLY from the injected store (no client-settable param).
 */
import { describe, it, expect } from "vitest";
import { activeChallenges } from "./rotation.js";
import { getChallenges } from "./service.js";
import type { ChallengeProgressRow, ChallengeStore } from "./store.js";

const USER = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const DAY_A = new Date("2026-06-03T15:30:00.000Z"); // a Wednesday
const DAY_B = new Date("2026-06-10T09:00:00.000Z"); // next week, different day

/** A fake store returning fixed progress rows keyed by challenge id. */
function fakeStore(rows: Record<string, ChallengeProgressRow>): ChallengeStore {
  return {
    async loadProgress(_userId, ids) {
      const out: Record<string, ChallengeProgressRow> = {};
      for (const id of ids) if (rows[id]) out[id] = rows[id]!;
      return out;
    },
  };
}

describe("getChallenges", () => {
  it("echoes server_time and returns one active daily + weekly challenge", async () => {
    const res = await getChallenges(null, DAY_A);
    expect(res.server_time).toBe(DAY_A.toISOString());
    expect(res.daily).toHaveLength(1);
    expect(res.weekly).toHaveLength(1);
    expect(res.daily[0]!.challenge.period).toBe("daily");
    expect(res.weekly[0]!.challenge.period).toBe("weekly");
  });

  it("auto-rotates the active challenge by server time (expire-by-window)", async () => {
    const a = await getChallenges(null, DAY_A);
    const b = await getChallenges(null, DAY_B);
    // A later UTC day / ISO week yields a different active instance id.
    expect(a.daily[0]!.challenge.id).not.toBe(b.daily[0]!.challenge.id);
    expect(a.weekly[0]!.challenge.period_key).not.toBe(b.weekly[0]!.challenge.period_key);
    // Each served instance matches the deterministic rotation for that instant.
    expect(a.daily[0]!.challenge.id).toBe(activeChallenges(DAY_A).daily.id);
    expect(b.weekly[0]!.challenge.id).toBe(activeChallenges(DAY_B).weekly.id);
  });

  it("zeroes progress and never reads the store for an anonymous caller", async () => {
    let touched = false;
    const store: ChallengeStore = {
      async loadProgress() {
        touched = true;
        return {};
      },
    };
    const res = await getChallenges(null, DAY_A, store);
    expect(touched).toBe(false);
    expect(res.daily[0]!.progress).toBe(0);
    expect(res.daily[0]!.status).toBe("active");
    expect(res.daily[0]!.reward_claimed).toBe(false);
  });

  it("overlays progress/status ONLY from the store (client cannot inject progress)", async () => {
    const { daily } = activeChallenges(DAY_A);
    const res = await getChallenges(
      USER,
      DAY_A,
      fakeStore({
        [daily.id]: {
          progress: 2,
          completed: false,
          completed_at: null,
          reward_claimed: false,
        },
      }),
    );
    expect(res.daily[0]!.progress).toBe(2);
    expect(res.daily[0]!.status).toBe("active");
    // The weekly challenge has no stored row → stays at zero (no phantom credit).
    expect(res.weekly[0]!.progress).toBe(0);
  });

  it("marks a completed challenge and surfaces its completion time", async () => {
    const { daily } = activeChallenges(DAY_A);
    const res = await getChallenges(
      USER,
      DAY_A,
      fakeStore({
        [daily.id]: {
          progress: daily.target,
          completed: true,
          completed_at: "2026-06-03T16:00:00.000Z",
          reward_claimed: true,
        },
      }),
    );
    expect(res.daily[0]!.status).toBe("completed");
    expect(res.daily[0]!.completed_at).toBe("2026-06-03T16:00:00.000Z");
    expect(res.daily[0]!.reward_claimed).toBe(true);
  });

  it("clamps an over-large stored progress to the target (never exceeds it)", async () => {
    const { daily } = activeChallenges(DAY_A);
    const res = await getChallenges(
      USER,
      DAY_A,
      fakeStore({
        [daily.id]: { progress: 99999, completed: false, completed_at: null, reward_claimed: false },
      }),
    );
    expect(res.daily[0]!.progress).toBe(daily.target);
  });
});
