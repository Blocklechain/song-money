/**
 * FREE-UNLOCK end-to-end behaviour (SPEC §10/§11, PHASE6 §7) — the unlocks path
 * honours an OPEN campaign free-unlock window: it grants the permanent unlock with
 * source 'free_campaign' and spends NO token; once the window is closed the same
 * player pays a token as usual. Driven against the faithful in-memory DB fake with
 * the free-unlock resolver + analytics emit injected (no campaign/analytics DB).
 *
 * REVERT-TO-CONFIRM: reverting the free-unlock branch in `unlockSong` (so it always
 * debits a token with source 'token') makes the "zero token debit / 'free_campaign'"
 * assertions below fail — the test catches the regression.
 */
import { vi, describe, it, expect, beforeEach } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { FreeUnlockDecision } from "../campaigns/free-unlock.js";
import { account, makeFakeDb, publishedSong, type FakeDb } from "../wallet/fake-db.js";

const h = vi.hoisted(() => ({ current: null as FakeDb | null }));
vi.mock("../../db.js", () => ({
  db: () => h.current as unknown as SupabaseClient,
}));

const { unlockSong } = await import("./service.js");

const USER = "11111111-1111-1111-1111-111111111111";
const SONG = "22222222-2222-2222-2222-222222222222";
const SONG2 = "33333333-3333-3333-3333-333333333333";
const CAMPAIGN = "44444444-4444-4444-4444-444444444444";

const open: () => Promise<FreeUnlockDecision> = async () => ({ eligible: true, campaign_id: CAMPAIGN });
const closed: () => Promise<FreeUnlockDecision> = async () => ({ eligible: false, campaign_id: null });

beforeEach(() => {
  h.current = null;
});

describe("unlockSong — OPEN free-unlock window (SPEC §11)", () => {
  it("grants with source 'free_campaign' and debits NO token", async () => {
    h.current = makeFakeDb({
      songs: [publishedSong(SONG)],
      token_accounts: [account(USER, "unlock", 100, 0)],
    });
    const emit = vi.fn(async () => true);

    const res = await unlockSong(USER, SONG, { resolveFree: open, emit });

    expect(res.unlocked).toBe(true);
    expect(res.already_unlocked).toBe(false);
    expect(res.source).toBe("free_campaign");

    const s = h.current._store;
    expect(s.token_transactions).toHaveLength(0); // ZERO token debit
    expect(s.token_accounts[0]!.free_balance).toBe(100); // untouched
    expect(s.player_song_unlocks).toHaveLength(1);
    expect(s.player_song_unlocks[0]!).toMatchObject({ user_id: USER, song_id: SONG, source: "free_campaign" });

    // Analytics producer (PHASE6 §1): unlock event carries the covering campaign.
    expect(emit).toHaveBeenCalledWith(
      expect.objectContaining({ kind: "unlock", song_id: SONG, campaign_id: CAMPAIGN }),
      USER,
    );
  });

  it("is idempotent — a replay never re-grants and never debits", async () => {
    h.current = makeFakeDb({
      songs: [publishedSong(SONG)],
      token_accounts: [account(USER, "unlock", 5, 0)],
    });
    const first = await unlockSong(USER, SONG, { resolveFree: open });
    expect(first.source).toBe("free_campaign");
    const replay = await unlockSong(USER, SONG, { resolveFree: open });
    expect(replay.already_unlocked).toBe(true);

    const s = h.current._store;
    expect(s.player_song_unlocks).toHaveLength(1); // one row ever
    expect(s.token_transactions).toHaveLength(0); // never debited
    expect(s.token_accounts[0]!.free_balance).toBe(5);
  });
});

describe("unlockSong — CLOSED free-unlock window falls back to the token path (SPEC §10)", () => {
  it("debits exactly one token with source 'token' when no window covers the song", async () => {
    h.current = makeFakeDb({
      songs: [publishedSong(SONG2)],
      token_accounts: [account(USER, "unlock", 100, 0)],
    });
    const emit = vi.fn(async () => true);

    const res = await unlockSong(USER, SONG2, { resolveFree: closed, emit });

    expect(res.source).toBe("token");
    const s = h.current._store;
    expect(s.token_transactions).toHaveLength(1);
    expect(s.token_transactions[0]!).toMatchObject({ delta: -1, source: "free" });
    expect(s.token_accounts[0]!.free_balance).toBe(99);
    expect(s.player_song_unlocks[0]!).toMatchObject({ song_id: SONG2, source: "token" });
    expect(emit).toHaveBeenCalledWith(
      expect.objectContaining({ kind: "unlock", song_id: SONG2, campaign_id: null }),
      USER,
    );
  });
});
