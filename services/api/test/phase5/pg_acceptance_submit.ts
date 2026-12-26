/**
 * REAL submit→award wiring for the Phase-5 acceptance e2e (SEAM 1). SPEC §9/§16.
 *
 * This proves the progression award is reachable THROUGH the real score-submit
 * path — not only by calling awardForAcceptedSubmission directly. It drives the
 * production `services/api/src/modules/scores/service.ts::submitScore`, which:
 *   1. recomputes the authoritative score from the submitted input events,
 *   2. commits the ranked submission, and ONLY for an accepted result,
 *   3. fires the progression award hook once and embeds the server-decided
 *      `progression_award` in the SubmissionResult (the client animates it).
 *
 * As in `pg_acceptance_award.ts`, the ONLY things faked are the DB-access seams:
 *   * the ScoreStore returns the session + the published chart the Python harness
 *     seeded and reports the submission the REAL `submit_score` RPC already
 *     committed (so there is no second competitive write), and resolves the song
 *     artist from the input;
 *   * the ProgressionStore returns the Python-resolved award context and CAPTURES
 *     the precomputed `award_progression` RPC arguments instead of hitting the DB.
 * The Python harness then persists those args via the REAL award_progression RPC
 * and reads GET /progression back. So every score / XP / level / rank / star /
 * challenge DECISION is the production TypeScript, reached via the real submit.
 *
 * Usage:
 *   node_modules/.bin/tsx services/api/test/phase5/pg_acceptance_submit.ts <input.json>
 * Prints ONE JSON object: { submission_result, rpc_args, result }.
 */
import { readFileSync } from "node:fs";
import type {
  Chart,
  ClientReportedScore,
  InputEvent,
  ProgressionAwardResult,
  ProgressionState,
  SongStarRecord,
  StarRating,
} from "@songmoney/contracts";
import { submitScore } from "../../src/modules/scores/service.js";
import type {
  CommitInput,
  CommittedSubmission,
  ExistingSubmission,
  ScoreStore,
  ShareableRow,
  SubmissionSession,
} from "../../src/modules/scores/store.js";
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
import { createInMemoryRateLimiter } from "../../src/modules/sessions/rate-limit.js";

interface Input {
  session: SubmissionSession;
  chart: Chart;
  committed: { submission_id: string; created_at: string; rank: number | null; personal_best: boolean };
  artist_id: string;
  input_events: InputEvent[];
  client_reported: ClientReportedScore;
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
  challenge_facts?: { daily?: { new_artist?: boolean }; weekly?: { new_artist?: boolean } };
}

/** A ScoreStore that serves the Python-seeded session/chart and echoes the
 * already-committed ranked submission (no second competitive write). */
class FixedScoreStore implements ScoreStore {
  constructor(private readonly input: Input) {}
  async getSession(): Promise<SubmissionSession | null> {
    return this.input.session;
  }
  async loadChart(): Promise<Chart> {
    return this.input.chart;
  }
  async existingSubmission(): Promise<ExistingSubmission | null> {
    return null; // a fresh submit; the real submit_score RPC already ran in Python
  }
  async commitSubmission(_input: CommitInput): Promise<CommittedSubmission> {
    const c = this.input.committed;
    return { submission_id: c.submission_id, created_at: c.created_at, rank: c.rank, personal_best: c.personal_best };
  }
  async loadSongArtist(): Promise<string | null> {
    return this.input.artist_id;
  }
  async getShareable(): Promise<ShareableRow | null> {
    return null;
  }
}

/** The capture ProgressionStore (same contract as pg_acceptance_award.ts). */
class CaptureProgressionStore implements ProgressionStore {
  committed: CommitAwardInput | null = null;
  constructor(private readonly input: Input) {}
  async awardedResult(): Promise<ProgressionAwardResult | null> {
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
    const prog = (over?: { progress?: number; completed?: boolean }): ChallengeProgressRow => ({
      progress: over?.progress ?? 0,
      completed: over?.completed ?? false,
      reward_claimed: false,
    });
    const facts = (over?: { new_artist?: boolean }): ChallengeFacts => ({
      stars_delta: 0,
      new_artist: over?.new_artist ?? false,
    });
    return {
      daily,
      weekly,
      progress: {
        [daily.id]: prog(this.input.challenge_progress?.daily),
        [weekly.id]: prog(this.input.challenge_progress?.weekly),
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
    console.error("pg_acceptance_submit: an input JSON path is required");
    return 1;
  }
  const input = JSON.parse(readFileSync(path, "utf8")) as Input;

  const scoreStore = new FixedScoreStore(input);
  const progStore = new CaptureProgressionStore(input);
  // The injected award hook fires the REAL award through the REAL submit path,
  // bound to the capture progression store (so it never hits the DB here).
  const award = (event: Parameters<typeof awardForAcceptedSubmission>[0]) =>
    awardForAcceptedSubmission(event, new Date(input.now), progStore);

  const limiter = createInMemoryRateLimiter();
  const limits = {
    session: { limit: 1_000_000, windowMs: 1000 },
    submission: { limit: 1_000_000, windowMs: 1000 },
  };

  const submission_result = await submitScore(
    input.session.user_id,
    { session_id: input.session.id, input_events: input.input_events, client_reported: input.client_reported },
    scoreStore,
    limiter,
    limits,
    award,
  );

  const c = progStore.committed;
  if (!c) {
    console.error("pg_acceptance_submit: award did not commit (submit path did not award an accepted submission)");
    return 1;
  }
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

  console.log(JSON.stringify({ submission_result, rpc_args, result: c.result }));
  return 0;
}

main().then((code) => process.exit(code));
