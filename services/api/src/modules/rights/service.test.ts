/**
 * Moderation-eligibility tests (SPEC §15, §18 step 13). Pure unit tests over an
 * in-memory `EligibilityStore` fake. Run with:
 *   cd services/api && node --import tsx --test "src/modules/rights/*.test.ts"
 */
import { test } from "vitest";
import assert from "node:assert/strict";
import type { EligibilityStore, SongFacts } from "./store.js";
import { checkModerationEligibility } from "./service.js";

const SONG = "11111111-1111-4111-8111-111111111111";
const ARTIST = "22222222-2222-4222-8222-222222222222";

interface FakeState {
  song: SongFacts | null;
  suspended: boolean;
  copyright: boolean;
  actionedReport: boolean;
}

function fakeStore(overrides: Partial<FakeState> = {}): EligibilityStore {
  const s: FakeState = {
    song: { id: SONG, artist_id: ARTIST, status: "ready" },
    suspended: false,
    copyright: false,
    actionedReport: false,
    ...overrides,
  };
  return {
    async getSong() {
      return s.song;
    },
    async isArtistSuspended() {
      return s.suspended;
    },
    async hasActiveCopyrightClaim() {
      return s.copyright;
    },
    async hasActionedReport() {
      return s.actionedReport;
    },
  };
}

test("a clean song is eligible with no reasons", async () => {
  const res = await checkModerationEligibility(fakeStore(), SONG);
  assert.equal(res.eligible, true);
  assert.deepEqual(res.reasons, []);
  assert.equal(res.song_id, SONG);
});

test("a missing song is ineligible: song_not_found", async () => {
  const res = await checkModerationEligibility(fakeStore({ song: null }), SONG);
  assert.equal(res.eligible, false);
  assert.deepEqual(res.reasons, ["song_not_found"]);
});

test("a moderator-removed song is ineligible: song_removed", async () => {
  const store = fakeStore({ song: { id: SONG, artist_id: ARTIST, status: "removed" } });
  const res = await checkModerationEligibility(store, SONG);
  assert.equal(res.eligible, false);
  assert.ok(res.reasons.includes("song_removed"));
});

test("a suspended artist blocks publication", async () => {
  const res = await checkModerationEligibility(fakeStore({ suspended: true }), SONG);
  assert.equal(res.eligible, false);
  assert.ok(res.reasons.includes("artist_suspended"));
});

test("an active copyright claim blocks publication", async () => {
  const res = await checkModerationEligibility(fakeStore({ copyright: true }), SONG);
  assert.equal(res.eligible, false);
  assert.ok(res.reasons.includes("copyright_claim_active"));
});

test("an actioned report blocks publication", async () => {
  const res = await checkModerationEligibility(fakeStore({ actionedReport: true }), SONG);
  assert.equal(res.eligible, false);
  assert.ok(res.reasons.includes("report_actioned"));
});

test("all blocking reasons are collected, not just the first", async () => {
  const store = fakeStore({
    song: { id: SONG, artist_id: ARTIST, status: "unpublished" },
    suspended: true,
    copyright: true,
    actionedReport: true,
  });
  const res = await checkModerationEligibility(store, SONG);
  assert.equal(res.eligible, false);
  assert.deepEqual(
    [...res.reasons].sort(),
    ["artist_suspended", "copyright_claim_active", "report_actioned", "song_unpublished"].sort(),
  );
});
