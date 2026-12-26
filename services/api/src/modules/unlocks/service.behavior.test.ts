/**
 * Unlock SERVICE behaviour tests (SPEC §10, §23). These drive the real
 * `unlockSong` against a faithful in-memory DB fake (migration-accurate trigger,
 * CHECK (>= 0), and the UNIQUE constraints) so the DB-level guarantees are
 * exercised with no Postgres and no cloud credentials:
 *   - spend-once + permanence (a replay / re-unlock never re-charges),
 *   - insufficient-balance rejection,
 *   - free-before-purchased spend ordering,
 *   - concurrent-unlock no double-spend,
 *   - the balance never goes negative.
 */
import { vi, describe, it, expect, beforeEach } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { AppError } from "@songmoney/shared";
import { account, makeFakeDb, publishedSong, type FakeDb } from "../wallet/fake-db.js";

// Swapped per test; the mocked `db()` returns whatever this holds.
const h = vi.hoisted(() => ({ current: null as FakeDb | null }));
vi.mock("../../db.js", () => ({
  db: () => h.current as unknown as SupabaseClient,
}));

// Imported AFTER the mock is registered so it binds to the mocked `db`.
const { unlockSong } = await import("./service.js");

const USER = "11111111-1111-1111-1111-111111111111";
const SONG = "22222222-2222-2222-2222-222222222222";

function seed(free: number, purchased: number, songs = [publishedSong(SONG)]): FakeDb {
  return makeFakeDb({ songs, token_accounts: [account(USER, "unlock", free, purchased)] });
}

beforeEach(() => {
  h.current = null;
});

describe("unlockSong — fresh spend", () => {
  it("spends exactly one token, records a permanent unlock, and reports the new balance", async () => {
    h.current = seed(100, 0);
    const res = await unlockSong(USER, SONG);

    expect(res.already_unlocked).toBe(false);
    expect(res.unlocked).toBe(true);
    expect(res.source).toBe("token");
    expect(res.unlock_balance).toEqual({ kind: "unlock", free_balance: 99, purchased_balance: 0, total: 99 });

    const s = h.current._store;
    expect(s.token_transactions).toHaveLength(1);
    expect(s.token_transactions[0]!).toMatchObject({ delta: -1, source: "free", kind: "unlock", balance_after: 99 });
    expect(s.player_song_unlocks).toHaveLength(1);
    expect(s.player_song_unlocks[0]!).toMatchObject({ user_id: USER, song_id: SONG, source: "token" });
    expect(s.token_accounts[0]!.free_balance).toBe(99);
  });
});

describe("unlockSong — permanence / idempotent replay (never re-charges)", () => {
  it("a second unlock of the same song spends nothing and stays unlocked", async () => {
    h.current = seed(2, 0);
    const first = await unlockSong(USER, SONG);
    expect(first.already_unlocked).toBe(false);

    const replay = await unlockSong(USER, SONG);
    expect(replay.already_unlocked).toBe(true);
    expect(replay.unlocked).toBe(true);
    expect(replay.unlock_balance.total).toBe(1); // unchanged after the first spend

    const s = h.current._store;
    expect(s.token_transactions).toHaveLength(1); // exactly one debit, ever
    expect(s.player_song_unlocks).toHaveLength(1); // exactly one unlock row
    expect(s.token_accounts[0]!.free_balance).toBe(1);
  });

  it("many replays never drive another spend", async () => {
    h.current = seed(5, 0);
    await unlockSong(USER, SONG);
    for (let i = 0; i < 10; i++) await unlockSong(USER, SONG);
    expect(h.current._store.token_transactions).toHaveLength(1);
    expect(h.current._store.token_accounts[0]!.free_balance).toBe(4);
  });
});

describe("unlockSong — insufficient balance", () => {
  it("rejects with 422 and spends nothing when both buckets are empty", async () => {
    h.current = seed(0, 0);
    await expect(unlockSong(USER, SONG)).rejects.toMatchObject({ code: "unprocessable", status: 422 });

    const s = h.current._store;
    expect(s.token_transactions).toHaveLength(0);
    expect(s.player_song_unlocks).toHaveLength(0);
    expect(s.token_accounts[0]!.free_balance).toBe(0);
    expect(s.token_accounts[0]!.purchased_balance).toBe(0);
  });

  it("rejects when there is no account row at all", async () => {
    h.current = makeFakeDb({ songs: [publishedSong(SONG)] });
    await expect(unlockSong(USER, SONG)).rejects.toBeInstanceOf(AppError);
    expect(h.current._store.player_song_unlocks).toHaveLength(0);
  });
});

describe("unlockSong — free-before-purchased ordering", () => {
  it("draws from the free bucket first, preserving the refundable purchased bucket", async () => {
    h.current = seed(1, 5);
    const res = await unlockSong(USER, SONG);

    expect(res.unlock_balance).toEqual({ kind: "unlock", free_balance: 0, purchased_balance: 5, total: 5 });
    const s = h.current._store;
    expect(s.token_transactions[0]!.source).toBe("free");
    expect(s.token_accounts[0]!.free_balance).toBe(0);
    expect(s.token_accounts[0]!.purchased_balance).toBe(5); // untouched
  });

  it("falls through to purchased only once free is exhausted", async () => {
    h.current = seed(0, 3);
    const res = await unlockSong(USER, SONG);
    expect(res.unlock_balance).toEqual({ kind: "unlock", free_balance: 0, purchased_balance: 2, total: 2 });
    expect(h.current._store.token_transactions[0]!.source).toBe("purchased");
  });
});

describe("unlockSong — only published songs", () => {
  it("rejects an unpublished song without spending", async () => {
    h.current = makeFakeDb({
      songs: [{ id: SONG, status: "ready" }],
      token_accounts: [account(USER, "unlock", 10, 0)],
    });
    await expect(unlockSong(USER, SONG)).rejects.toBeInstanceOf(AppError);
    expect(h.current._store.token_transactions).toHaveLength(0);
  });

  it("rejects a missing song", async () => {
    h.current = seed(10, 0, []);
    await expect(unlockSong(USER, SONG)).rejects.toMatchObject({ code: "not_found" });
  });
});

describe("unlockSong — concurrency (no double-spend, balance never negative)", () => {
  it("two concurrent unlocks of the SAME song spend exactly one token", async () => {
    h.current = seed(1, 0);
    const song2 = SONG;
    const results = await Promise.allSettled([unlockSong(USER, song2), unlockSong(USER, song2)]);

    const fulfilled = results.filter((r) => r.status === "fulfilled");
    expect(fulfilled).toHaveLength(2); // both converge on "unlocked"
    const s = h.current._store;
    expect(s.token_transactions).toHaveLength(1); // ONE debit
    expect(s.player_song_unlocks).toHaveLength(1); // ONE permanent unlock
    expect(s.token_accounts[0]!.free_balance).toBe(0);
    expect(s.token_accounts[0]!.free_balance).toBeGreaterThanOrEqual(0);
  });

  it("two concurrent unlocks of DIFFERENT songs with one token: one wins, one is rejected", async () => {
    const songA = "33333333-3333-3333-3333-333333333333";
    const songB = "44444444-4444-4444-4444-444444444444";
    h.current = makeFakeDb({
      songs: [publishedSong(songA), publishedSong(songB)],
      token_accounts: [account(USER, "unlock", 1, 0)],
    });

    const results = await Promise.allSettled([unlockSong(USER, songA), unlockSong(USER, songB)]);
    const fulfilled = results.filter((r) => r.status === "fulfilled");
    const rejected = results.filter((r) => r.status === "rejected") as PromiseRejectedResult[];

    expect(fulfilled).toHaveLength(1);
    expect(rejected).toHaveLength(1);
    expect((rejected[0]!.reason as AppError).code).toBe("unprocessable");

    const s = h.current._store;
    expect(s.token_transactions).toHaveLength(1); // only the winner debited
    expect(s.player_song_unlocks).toHaveLength(1);
    expect(s.token_accounts[0]!.free_balance).toBe(0);
    expect(s.token_accounts[0]!.free_balance).toBeGreaterThanOrEqual(0);
  });

  it("N concurrent unlocks never overspend: exactly `balance` succeed and it never goes negative", async () => {
    const songs = Array.from({ length: 6 }, (_, i) => `55555555-5555-5555-5555-00000000000${i}`);
    h.current = makeFakeDb({
      songs: songs.map((id) => publishedSong(id)),
      token_accounts: [account(USER, "unlock", 2, 0)],
    });

    const results = await Promise.allSettled(songs.map((id) => unlockSong(USER, id)));
    const fulfilled = results.filter((r) => r.status === "fulfilled");

    expect(fulfilled).toHaveLength(2); // exactly the 2 tokens available
    const s = h.current._store;
    expect(s.token_transactions).toHaveLength(2);
    expect(s.player_song_unlocks).toHaveLength(2);
    expect(s.token_accounts[0]!.free_balance).toBe(0);
    expect(s.token_accounts[0]!.free_balance).toBeGreaterThanOrEqual(0);
  });
});
