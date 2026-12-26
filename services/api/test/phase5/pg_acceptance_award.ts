/**
 * REAL progression award for the real-Postgres Phase-5 acceptance e2e
 * (tests/e2e/test_e2e_phase5_progression.py). SPEC §9, §16, §21, §24.
 *
 * Progression is SERVER-AUTHORITATIVE and granted ONLY on an accepted ranked
 * submission (SPEC §9/§16). This runner drives the REAL award orchestration —
 * `services/api/src/modules/progression/service.ts::awardForAcceptedSubmission`
 * — with its PURE engines (award.ts XP/level/rank/stars, achievements/rules,
 * challenges/rotation + rules). The ONLY thing mirrored for the pg-only test
 * environment is the DB-access seam: the Python harness resolves the award
 * CONTEXT from real Postgres (exactly as `progression/store.ts::loadAwardContext`
 * queries it) and passes it in here; this runner runs the production award math
 * and prints the precomputed `award_progression` RPC arguments, which the Python
 * harness then persists by invoking the REAL `award_progression` SECURITY
 * DEFINER RPC (supabase/migrations/0008) against real Postgres. So every XP /
 * level / rank / star / achievement / challenge DECISION is the production TS,
 * exactly like the Phase-4 `pg_acceptance_recompute.ts` runner.
 *
 * Usage (tsx, no build step):
 *   node_modules/.bin/tsx services/api/test/phase5/pg_acceptance_award.ts <input.json>
 * where <input.json> = {
 *   event: ProgressionAwardEvent,
 *   now: ISO-8601 string,
 *   context: { state, first_clear, prior_chart_stars, first_song, first_artist, already_unlocked: string[] },
 *   challenge_progress?: { daily?: {progress,completed}, weekly?: {progress,completed} },
 *   challenge_facts?:    { daily?: {new_artist}, weekly?: {new_artist} }
 * }
 * Prints ONE JSON object: { rpc_args, result } where rpc_args is the exact
 * named-argument payload for award_progression.
 */
import { readFileSync } from "node:fs";
import type {
  Challenge,
  ProgressionAwardEvent,
  ProgressionAwardResult,
  ProgressionState,
  SongStarRecord,
  StarRating,
} from "@songmoney/contracts";
import { awardForAcceptedSubmission } from "../../src/modules/progression/service.js";
import { activeChallenges } from "../../src/modules/challenges/rotation.js";
import type {
  AwardContextRow,
  ChallengeProgressRow,
  ChallengeStateRow,
  CommitAwardInput,
  ProgressionStore,
} from "../../src/modules/progression/store.js";
import type { ChallengeFacts } from "../../src/modules/challenges/rules.js";

interface Input {
  event: ProgressionAwardEvent;
  now: string;
  context: {
    state: ProgressionState;
    first_clear: boolean;
    prior_chart_stars: number;
    first_song: boolean;
    first_artist: boolean;
    already_unlocked: string[];
  };
  challenge_progress?: {
    daily?: { progress?: number; completed?: boolean };
    weekly?: { progress?: number; completed?: boolean };
  };
  challenge_facts?: {
    daily?: { new_artist?: boolean };
    weekly?: { new_artist?: boolean };
  };
}

/**
 * A store faithful to the `award_progression` contract that returns the
 * Python-resolved context and CAPTURES the commit input (the precomputed RPC
 * args) instead of hitting the DB. The challenge state uses the REAL
 * deterministic rotation for `now` + the provided progress/facts (the
 * production store currently returns zeroed progress + conservative facts;
 * docs/PROGRESSION.md §Persistence), so the advance math is production-faithful.
 */
class CaptureStore implements ProgressionStore {
  committed: CommitAwardInput | null = null;
  constructor(private readonly input: Input) {}

  async awardedResult(): Promise<ProgressionAwardResult | null> {
    // DB idempotency is exercised separately by invoking award_progression
    // twice against real Postgres; the service-level short-circuit is unit
    // tested in service.test.ts. Here we always run the full award.
    return null;
  }

  async loadAwardContext(): Promise<AwardContextRow> {
    const c = this.input.context;
    return {
      state: c.state,
      first_clear: c.first_clear,
      prior_chart_stars: (c.prior_chart_stars as StarRating) ?? 0,
      first_song: c.first_song,
      first_artist: c.first_artist,
      already_unlocked: new Set<string>(c.already_unlocked ?? []),
    };
  }

  async loadChallengeState(): Promise<ChallengeStateRow> {
    const now = new Date(this.input.now);
    const { daily, weekly } = activeChallenges(now);
    const prog = (ch: Challenge, over?: { progress?: number; completed?: boolean }): ChallengeProgressRow => ({
      progress: over?.progress ?? 0,
      completed: over?.completed ?? false,
      reward_claimed: false,
    });
    const facts = (over?: { new_artist?: boolean }): ChallengeFacts => ({
      stars_delta: 0, // the service overrides daily/weekly stars_delta with the core delta
      new_artist: over?.new_artist ?? false,
    });
    return {
      daily,
      weekly,
      progress: {
        [daily.id]: prog(daily, this.input.challenge_progress?.daily),
        [weekly.id]: prog(weekly, this.input.challenge_progress?.weekly),
      },
      facts: {
        [daily.id]: facts(this.input.challenge_facts?.daily),
        [weekly.id]: facts(this.input.challenge_facts?.weekly),
      },
    };
  }

  async commitAward(input: CommitAwardInput): Promise<{ created_at: string }> {
    this.committed = input;
    return { created_at: this.input.now };
  }

  async getProgression(): Promise<{ state: ProgressionState; song_stars: SongStarRecord[] } | null> {
    return null;
  }
}

async function main(): Promise<number> {
  const path = process.argv[2];
  if (!path) {
    console.error("pg_acceptance_award: an input JSON path is required");
    return 1;
  }
  const input = JSON.parse(readFileSync(path, "utf8")) as Input;
  const store = new CaptureStore(input);
  const result = await awardForAcceptedSubmission(input.event, new Date(input.now), store);
  const c = store.committed;
  if (!c) {
    console.error("pg_acceptance_award: award did not commit (no capture)");
    return 1;
  }

  // The exact named-argument payload scores/store.ts::commitAward passes to the
  // award_progression RPC — the Python harness persists these verbatim.
  const rpc_args = {
    p_submission_id: c.submission_id,
    p_user_id: c.user_id,
    p_song_id: c.song_id,
    p_difficulty: c.difficulty,
    p_chart_stars: c.chart_stars,
    p_xp_delta: c.xp_delta,
    p_new_xp: c.new_state.xp,
    p_new_level: c.new_state.level,
    p_new_rank: c.new_state.rank,
    p_stars_delta: c.stars_delta,
    p_new_total_stars: c.new_state.stars,
    p_totals: c.new_state.totals,
    p_achievement_codes: c.achievement_codes,
    p_challenge_updates: c.challenge_updates,
    p_result: c.result,
  };

  console.log(JSON.stringify({ rpc_args, result }));
  return 0;
}

main().then((code) => process.exit(code));
