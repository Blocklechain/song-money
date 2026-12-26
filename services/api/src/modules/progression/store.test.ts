/**
 * PROGRESSION STORE — challenge-state read (SPEC §9/§16, seam 2 anti-farm).
 *
 * The award path's `loadChallengeState` MUST read the player's REAL per-period
 * `challenge_progress` (mirroring the GET path) so a completed challenge's
 * `reward_xp` is granted EXACTLY ONCE per period. The previous stub returned
 * `{progress:0, completed:false}` unconditionally, so every accepted replay
 * (a new submission_id the award ledger does not stop) re-completed the daily
 * challenge and re-folded its reward_xp into the grant — a farm.
 *
 * REGRESSION: with the real read, an ALREADY-COMPLETED daily challenge grants no
 * further reward_xp on replay, while the completion TRANSITION grants it once.
 * Revert `loadChallengeState` to the zero stub → the "already completed" case
 * re-grants (challenge_bonus > 0) and this suite FAILS.
 */
import { describe, it, expect } from "vitest";
import type { ProgressionAwardEvent, ProgressionAwardResult, SongStarRecord } from "@songmoney/contracts";
import { supabaseProgressionStore } from "./store.js";
import type { ChallengeUpdate, CommitAwardInput, ProgressionStore } from "./store.js";
import { awardForAcceptedSubmission } from "./service.js";
import { freshState } from "./award.js";
import { activeChallenges } from "../challenges/rotation.js";
import type { ChallengeProgressRow, ChallengeStore } from "../challenges/store.js";

const USER = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const SONG = "22222222-2222-4222-8222-222222222222";
const ARTIST = "44444444-4444-4444-8444-444444444444";
const CHART = "33333333-3333-4333-8333-333333333333";
const SUB = "11111111-1111-4111-8111-111111111111";
// A UTC instant whose deterministic rotation selects a `play_songs` challenge for
// the daily window (asserted below), so one accepted play advances it by 1.
const NOW = new Date("2026-06-11T12:00:00.000Z");

/** A replay perfect play: NOT a first clear / PB → diminished grant (SPEC §9). */
function replayEvent(over: Partial<ProgressionAwardEvent> = {}): ProgressionAwardEvent {
  return {
    submission_id: SUB,
    user_id: USER,
    song_id: SONG,
    artist_id: ARTIST,
    chart_id: CHART,
    difficulty: "hard",
    chart_version: 1,
    score: 1000,
    max_score: 1000,
    accuracy: 1,
    max_combo: 400,
    grade: "S",
    full_combo: true,
    perfect_play: true,
    personal_best: false,
    created_at: NOW.toISOString(),
    ...over,
  };
}

/** A ChallengeStore returning fixed stored rows keyed by challenge id. */
function fakeChallengeStore(rows: Record<string, ChallengeProgressRow>): ChallengeStore {
  return {
    async loadProgress(_userId, ids) {
      const out: Record<string, ChallengeProgressRow> = {};
      for (const id of ids) if (rows[id]) out[id] = rows[id]!;
      return out;
    },
  };
}

/**
 * A ProgressionStore that uses the REAL `loadChallengeState` (the code under
 * test, wired to the given challenge store) but fakes the rest in-memory, so the
 * award runs end-to-end without a DB.
 */
function storeWithRealChallengeRead(challengeStore: ChallengeStore): {
  store: ProgressionStore;
  committed: CommitAwardInput[];
} {
  const real = supabaseProgressionStore(challengeStore);
  const committed: CommitAwardInput[] = [];
  const store: ProgressionStore = {
    async awardedResult() {
      return null;
    },
    async loadAwardContext() {
      return {
        state: freshState(USER, NOW.toISOString()),
        first_clear: false, // a replay
        prior_chart_stars: 3, // already 3-star → stars_delta 0
        first_song: false,
        first_artist: false,
        already_unlocked: new Set<string>(),
      };
    },
    loadChallengeState: real.loadChallengeState, // THE REAL READ (seam 2)
    async commitAward(input) {
      committed.push(input);
      return { created_at: NOW.toISOString() };
    },
    async getProgression() {
      return { state: freshState(USER, NOW.toISOString()), song_stars: [] as SongStarRecord[] };
    },
  };
  return { store, committed };
}

describe("supabaseProgressionStore.loadChallengeState (seam 2)", () => {
  it("reads the player's REAL stored progress + completion for the active period", async () => {
    const { daily } = activeChallenges(NOW);
    expect(daily.kind).toBe("play_songs"); // self-check: this date picks play_songs daily
    const challengeStore = fakeChallengeStore({
      [daily.id]: { progress: daily.target, completed: true, completed_at: NOW.toISOString(), reward_claimed: false },
    });
    const state = await supabaseProgressionStore(challengeStore).loadChallengeState(USER, replayEvent(), NOW);
    expect(state.daily.id).toBe(daily.id);
    expect(state.progress[daily.id]!.completed).toBe(true);
    expect(state.progress[daily.id]!.progress).toBe(daily.target);
    // A challenge with no stored row stays at zero (no phantom credit).
    expect(state.progress[state.weekly.id]!.completed).toBe(false);
    expect(state.progress[state.weekly.id]!.progress).toBe(0);
  });

  it("grants a completed daily challenge's reward_xp ONCE, never again on replay", async () => {
    const { daily } = activeChallenges(NOW);
    expect(daily.kind).toBe("play_songs");

    // (A) Completion TRANSITION: stored just below target → the play crosses it.
    {
      const { store } = storeWithRealChallengeRead(
        fakeChallengeStore({
          [daily.id]: { progress: daily.target - 1, completed: false, completed_at: null, reward_claimed: false },
        }),
      );
      const res: ProgressionAwardResult = await awardForAcceptedSubmission(replayEvent(), NOW, store);
      const adv = res.challenges_advanced.find((a) => a.challenge_id === daily.id);
      expect(adv?.completed).toBe(true);
      expect(res.xp_breakdown.challenge_bonus).toBe(daily.reward_xp);
    }

    // (B) ALREADY COMPLETED: a subsequent replay must NOT re-grant the reward.
    {
      const { store, committed } = storeWithRealChallengeRead(
        fakeChallengeStore({
          [daily.id]: { progress: daily.target, completed: true, completed_at: NOW.toISOString(), reward_claimed: false },
        }),
      );
      const res: ProgressionAwardResult = await awardForAcceptedSubmission(replayEvent(), NOW, store);
      const adv = res.challenges_advanced.find((a) => a.challenge_id === daily.id);
      // The challenge may still record progress, but completion/reward fire once.
      expect(adv?.completed ?? false).toBe(false);
      expect(res.xp_breakdown.challenge_bonus).toBe(0);
      // The persisted update keeps completion monotonic and grants no new reward.
      const upd = committed[0]!.challenge_updates.find((u: ChallengeUpdate) => u.challenge_id === daily.id);
      if (upd) expect(upd.reward_xp).toBe(daily.reward_xp); // template value only; grant is 0 (adv.reward_xp)
    }
  });
});
