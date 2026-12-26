/**
 * FREE-UNLOCK enforcement + server-time status-boundary tests (SPEC §11, §23).
 * All timestamps are passed in explicitly — never `Date.now()` — so the
 * draft/scheduled/active/expired transitions are asserted at exact boundaries.
 */
import { describe, it, expect } from "vitest";
import { effectiveStatus } from "./rules.js";
import { isSongFreeUnlockable, resolveFreeUnlock, type FreeUnlockCandidate } from "./free-unlock.js";
import type { CampaignStore } from "./store.js";

const START = "2026-06-10T00:00:00.000Z";
const END = "2026-06-20T00:00:00.000Z";
const at = (iso: string) => new Date(iso);

describe("effectiveStatus — server-time boundaries", () => {
  const published = { status: "active", starts_at: START, ends_at: END };

  it("is scheduled strictly before starts_at", () => {
    expect(effectiveStatus(published, at("2026-06-09T23:59:59.999Z"))).toBe("scheduled");
  });
  it("is active exactly at starts_at (inclusive)", () => {
    expect(effectiveStatus(published, at(START))).toBe("active");
  });
  it("is active between the bounds", () => {
    expect(effectiveStatus(published, at("2026-06-15T00:00:00.000Z"))).toBe("active");
  });
  it("is active strictly before ends_at", () => {
    expect(effectiveStatus(published, at("2026-06-19T23:59:59.999Z"))).toBe("active");
  });
  it("is expired exactly at ends_at (inclusive)", () => {
    expect(effectiveStatus(published, at(END))).toBe("expired");
  });
  it("is expired after ends_at", () => {
    expect(effectiveStatus(published, at("2026-07-01T00:00:00.000Z"))).toBe("expired");
  });
  it("passes draft and archived through regardless of clock", () => {
    expect(effectiveStatus({ status: "draft", starts_at: START, ends_at: END }, at("2026-06-15T00:00:00Z"))).toBe(
      "draft",
    );
    expect(effectiveStatus({ status: "archived", starts_at: START, ends_at: END }, at("2026-06-15T00:00:00Z"))).toBe(
      "archived",
    );
  });
  it("an open-ended published campaign (no ends_at) never expires", () => {
    expect(effectiveStatus({ status: "active", starts_at: START, ends_at: null }, at("2030-01-01T00:00:00Z"))).toBe(
      "active",
    );
  });
});

function candidate(over: Partial<FreeUnlockCandidate> = {}): FreeUnlockCandidate {
  return {
    campaign_id: "c1",
    free_unlock: true,
    status: "active",
    starts_at: START,
    ends_at: END,
    free_unlock_starts_at: null, // opens with the campaign
    free_unlock_ends_at: null, // runs to the campaign end
    ...over,
  };
}

describe("isSongFreeUnlockable (pure, server clock)", () => {
  const during = at("2026-06-15T00:00:00.000Z");

  it("grants when the campaign is active, the flag is set, and the window is open", () => {
    expect(isSongFreeUnlockable([candidate()], during)).toEqual({ eligible: true, campaign_id: "c1" });
  });

  it("does NOT grant when the song is not flagged free_unlock", () => {
    expect(isSongFreeUnlockable([candidate({ free_unlock: false })], during).eligible).toBe(false);
  });

  it("does NOT grant before the campaign starts (scheduled)", () => {
    expect(isSongFreeUnlockable([candidate()], at("2026-06-01T00:00:00Z")).eligible).toBe(false);
  });

  it("does NOT grant after the campaign ends (expired)", () => {
    expect(isSongFreeUnlockable([candidate()], at("2026-06-25T00:00:00Z")).eligible).toBe(false);
  });

  it("does NOT grant when the free-unlock sub-window is closed though the campaign is active", () => {
    const narrow = candidate({
      free_unlock_starts_at: "2026-06-11T00:00:00.000Z",
      free_unlock_ends_at: "2026-06-12T00:00:00.000Z",
    });
    expect(isSongFreeUnlockable([narrow], during).eligible).toBe(false); // during is 06-15, past the sub-window
    expect(isSongFreeUnlockable([narrow], at("2026-06-11T12:00:00Z")).eligible).toBe(true);
  });

  it("grants from the first eligible campaign when several list the song", () => {
    const res = isSongFreeUnlockable(
      [candidate({ campaign_id: "x", free_unlock: false }), candidate({ campaign_id: "y" })],
      during,
    );
    expect(res).toEqual({ eligible: true, campaign_id: "y" });
  });
});

describe("resolveFreeUnlock (server-backed)", () => {
  const store = {
    async freeUnlockCandidatesForSong(songId: string) {
      return songId === "free-song" ? [candidate()] : [];
    },
  } as unknown as CampaignStore;

  it("reads candidates and applies the server clock", async () => {
    expect(await resolveFreeUnlock("free-song", at("2026-06-15T00:00:00Z"), store)).toEqual({
      eligible: true,
      campaign_id: "c1",
    });
  });
  it("is ineligible for a song in no free-unlock campaign", async () => {
    expect((await resolveFreeUnlock("paid-song", at("2026-06-15T00:00:00Z"), store)).eligible).toBe(false);
  });
});
