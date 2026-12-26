/**
 * Progression data access (SPEC §9, §17). All DB IO behind the `ProgressionStore`
 * seam so the service is unit-tested against an in-memory fake (no DB/cloud).
 *
 * The award write is a SINGLE atomic, idempotent transaction — like the economy
 * spends (0006) and the ranked write (0007) it is a SECURITY DEFINER Postgres
 * function, `award_progression`, OWNED BY THIS MODULE's migration
 * (`supabase/migrations/0008_progression_challenges.sql`). The service computes
 * ALL the math in TypeScript (award.ts / achievements/rules / challenges/rules)
 * and passes precomputed deltas; the RPC only persists them atomically and
 * dedupes by `submission_id` (exactly-once award — SPEC §9/§16).
 */
import { AppError } from "@songmoney/shared";
import type {
  Challenge,
  ChallengePeriod,
  ProgressionAwardEvent,
  ProgressionAwardResult,
  ProgressionState,
  SongStarRecord,
  StarRating,
} from "@songmoney/contracts";
import { db } from "../../db.js";
import type { AwardContext } from "./award.js";
import type { ChallengeFacts } from "../challenges/rules.js";
import { supabaseChallengeStore, type ChallengeStore } from "../challenges/store.js";

function isMissingFunction(error: { code?: string; message?: string }): boolean {
  if (error?.code === "PGRST202") return true;
  const msg = (error?.message ?? "").toLowerCase();
  return msg.includes("could not find the function") || msg.includes("does not exist");
}

/** Award context + the set of achievement codes the player already holds. */
export interface AwardContextRow extends AwardContext {
  already_unlocked: Set<string>;
}

/** Per-challenge progress snapshot the service advances. */
export interface ChallengeProgressRow {
  progress: number;
  completed: boolean;
  reward_claimed: boolean;
}

/** Everything the service needs to advance the active challenges. */
export interface ChallengeStateRow {
  daily: Challenge;
  weekly: Challenge;
  /** Keyed by `challenge.id`. */
  progress: Record<string, ChallengeProgressRow>;
  /** Keyed by `challenge.id`; window-scoped facts (new_artist, etc.). */
  facts: Record<string, ChallengeFacts>;
}

/** One challenge upsert the atomic award persists. */
export interface ChallengeUpdate {
  challenge_id: string;
  period: ChallengePeriod;
  period_key: string;
  kind: string;
  title: string;
  description: string;
  target: number;
  params: Record<string, unknown>;
  reward_xp: number;
  reward_badge: string | null;
  starts_at: string;
  ends_at: string;
  progress: number;
  completed: boolean;
}

/** The precomputed deltas handed to `award_progression`. */
export interface CommitAwardInput {
  submission_id: string;
  user_id: string;
  song_id: string;
  difficulty: string;
  /** New best star rating for this chart (upsert player_song_stars). */
  chart_stars: StarRating;
  xp_delta: number;
  new_state: ProgressionState;
  stars_delta: number;
  achievement_codes: string[];
  challenge_updates: ChallengeUpdate[];
  /** The full result JSON stored in the ledger for idempotent replay. */
  result: ProgressionAwardResult;
}

export interface ProgressionStore {
  /** If this submission was already awarded, return the stored result (idempotent). */
  awardedResult(submissionId: string): Promise<ProgressionAwardResult | null>;
  /** Resolve the award context (prior state, first-clear/song/artist, chart stars). */
  loadAwardContext(event: ProgressionAwardEvent): Promise<AwardContextRow>;
  /** Resolve the active challenges + the player's progress + window facts. */
  loadChallengeState(userId: string, event: ProgressionAwardEvent, now: Date): Promise<ChallengeStateRow>;
  /** Persist the whole award atomically + idempotently; returns the stored created_at. */
  commitAward(input: CommitAwardInput): Promise<{ created_at: string }>;
  /** Read the player's progression snapshot + per-chart stars (null if none). */
  getProgression(userId: string): Promise<{ state: ProgressionState; song_stars: SongStarRecord[] } | null>;
}

export function supabaseProgressionStore(
  challengeStore: ChallengeStore = supabaseChallengeStore(),
): ProgressionStore {
  return {
    async awardedResult(submissionId) {
      const { data, error } = await db()
        .from("progression_awards")
        .select("result")
        .eq("submission_id", submissionId)
        .maybeSingle();
      if (error) {
        if (isMissingFunction(error)) return null; // table not yet migrated
        throw AppError.internal(`progression: award ledger read failed: ${error.message}`);
      }
      return (data?.result as ProgressionAwardResult | undefined) ?? null;
    },

    async loadAwardContext(event) {
      // Prior progression snapshot (null → fresh level-1 player, created by the RPC).
      const { data: prog, error: pErr } = await db()
        .from("player_progression")
        .select("xp, level, rank_tier, stars, updated_at")
        .eq("user_id", event.user_id)
        .maybeSingle();
      if (pErr) throw AppError.internal(`progression: state read failed: ${pErr.message}`);

      // Prior best star rating for THIS chart.
      const { data: star } = await db()
        .from("player_song_stars")
        .select("stars")
        .eq("user_id", event.user_id)
        .eq("song_id", event.song_id)
        .eq("difficulty", event.difficulty)
        .maybeSingle();

      // Cumulative totals + first-clear / first-song / first-artist flags are
      // derived from prior accepted submissions. The heavy aggregate belongs in a
      // per-user progression_totals row maintained by the award RPC; until that is
      // wired the service treats missing totals as zeroed (see README "scope").
      const { data: totalsRow } = await db()
        .from("player_progression_totals")
        .select(
          "songs_played, distinct_songs, distinct_artists, ranked_submissions, full_combos, perfect_plays, s_grades, best_combo",
        )
        .eq("user_id", event.user_id)
        .maybeSingle();

      const { count: priorChartCount } = await db()
        .from("score_submissions")
        .select("id", { count: "exact", head: true })
        .eq("user_id", event.user_id)
        .eq("chart_id", event.chart_id)
        .eq("flagged", false);

      const state: ProgressionState = prog
        ? {
            user_id: event.user_id,
            xp: Number(prog.xp),
            level: prog.level as number,
            rank: prog.rank_tier as ProgressionState["rank"],
            stars: prog.stars as number,
            totals: {
              songs_played: Number(totalsRow?.songs_played ?? 0),
              distinct_songs: Number(totalsRow?.distinct_songs ?? 0),
              distinct_artists: Number(totalsRow?.distinct_artists ?? 0),
              ranked_submissions: Number(totalsRow?.ranked_submissions ?? 0),
              full_combos: Number(totalsRow?.full_combos ?? 0),
              perfect_plays: Number(totalsRow?.perfect_plays ?? 0),
              s_grades: Number(totalsRow?.s_grades ?? 0),
              best_combo: Number(totalsRow?.best_combo ?? 0),
            },
            updated_at: (prog.updated_at as string) ?? event.created_at,
          }
        : {
            user_id: event.user_id,
            xp: 0,
            level: 1,
            rank: "rookie",
            stars: 0,
            totals: {
              songs_played: 0,
              distinct_songs: 0,
              distinct_artists: 0,
              ranked_submissions: 0,
              full_combos: 0,
              perfect_plays: 0,
              s_grades: 0,
              best_combo: 0,
            },
            updated_at: event.created_at,
          };

      const { data: unlocked } = await db()
        .from("player_achievements")
        .select("achievements!inner(code)")
        .eq("user_id", event.user_id);
      const alreadyUnlocked = new Set<string>(
        (unlocked ?? []).flatMap((r) => {
          const a = (r as { achievements?: { code?: string } | { code?: string }[] }).achievements;
          const first = Array.isArray(a) ? a[0] : a;
          return first?.code ? [first.code] : [];
        }),
      );

      return {
        state,
        first_clear: (priorChartCount ?? 0) === 0,
        prior_chart_stars: (star?.stars as StarRating | undefined) ?? 0,
        first_song: state.totals.distinct_songs === 0 ? true : false, // best-effort (see README)
        first_artist: state.totals.distinct_artists === 0 ? true : false,
        already_unlocked: alreadyUnlocked,
      };
    },

    async loadChallengeState(userId, _event, now) {
      // The challenges module owns the rotation; the period key is baked into each
      // challenge id (`${period_key}:${slug}`), so reading the player's REAL
      // `challenge_progress` rows for the CURRENT daily/weekly ids is period-scoped
      // automatically. Mirroring the GET path (challenges/store.ts) is what makes a
      // completed challenge's reward grant EXACTLY ONCE per period: `completed` is
      // honored across submissions so a diminished replay never re-grants reward_xp
      // (anti-farm, SPEC §9/§16). A new period yields new ids → fresh progress.
      const { activeChallenges } = await import("../challenges/rotation.js");
      const { daily, weekly } = activeChallenges(now);
      const stored = await challengeStore.loadProgress(userId, [daily.id, weekly.id]);
      const row = (id: string): ChallengeProgressRow => {
        const s = stored[id];
        return {
          progress: s?.progress ?? 0,
          completed: s?.completed ?? false,
          reward_claimed: s?.reward_claimed ?? false,
        };
      };
      // Window-scoped facts (per-window distinct-artist tracking) remain
      // conservative (new_artist=false → never over-credits); the service
      // overrides each challenge's stars_delta with the authoritative core delta.
      return {
        daily,
        weekly,
        progress: { [daily.id]: row(daily.id), [weekly.id]: row(weekly.id) },
        facts: {
          [daily.id]: { stars_delta: 0, new_artist: false },
          [weekly.id]: { stars_delta: 0, new_artist: false },
        },
      };
    },

    async commitAward(input) {
      const { data, error } = await db().rpc("award_progression", {
        p_submission_id: input.submission_id,
        p_user_id: input.user_id,
        p_song_id: input.song_id,
        p_difficulty: input.difficulty,
        p_chart_stars: input.chart_stars,
        p_xp_delta: input.xp_delta,
        p_new_xp: input.new_state.xp,
        p_new_level: input.new_state.level,
        p_new_rank: input.new_state.rank,
        p_stars_delta: input.stars_delta,
        p_new_total_stars: input.new_state.stars,
        p_totals: input.new_state.totals,
        p_achievement_codes: input.achievement_codes,
        p_challenge_updates: input.challenge_updates,
        p_result: input.result,
      });
      if (error) {
        if (isMissingFunction(error)) {
          throw AppError.internal(
            "progression.commitAward: the award_progression RPC migration (0008) has not been applied",
          );
        }
        throw AppError.internal(`progression: award commit failed: ${error.message}`);
      }
      const row = (data ?? {}) as { created_at?: string };
      return { created_at: row.created_at ?? new Date().toISOString() };
    },

    async getProgression(userId) {
      const { data: prog, error } = await db()
        .from("player_progression")
        .select("xp, level, rank_tier, stars, updated_at")
        .eq("user_id", userId)
        .maybeSingle();
      if (error) throw AppError.internal(`progression: read failed: ${error.message}`);
      if (!prog) return null;
      const { data: totalsRow } = await db()
        .from("player_progression_totals")
        .select(
          "songs_played, distinct_songs, distinct_artists, ranked_submissions, full_combos, perfect_plays, s_grades, best_combo",
        )
        .eq("user_id", userId)
        .maybeSingle();
      const { data: stars } = await db()
        .from("player_song_stars")
        .select("song_id, difficulty, stars, updated_at")
        .eq("user_id", userId);
      const state: ProgressionState = {
        user_id: userId,
        xp: Number(prog.xp),
        level: prog.level as number,
        rank: prog.rank_tier as ProgressionState["rank"],
        stars: prog.stars as number,
        totals: {
          songs_played: Number(totalsRow?.songs_played ?? 0),
          distinct_songs: Number(totalsRow?.distinct_songs ?? 0),
          distinct_artists: Number(totalsRow?.distinct_artists ?? 0),
          ranked_submissions: Number(totalsRow?.ranked_submissions ?? 0),
          full_combos: Number(totalsRow?.full_combos ?? 0),
          perfect_plays: Number(totalsRow?.perfect_plays ?? 0),
          s_grades: Number(totalsRow?.s_grades ?? 0),
          best_combo: Number(totalsRow?.best_combo ?? 0),
        },
        updated_at: (prog.updated_at as string) ?? new Date().toISOString(),
      };
      const song_stars: SongStarRecord[] = (stars ?? []).map((s) => ({
        song_id: s.song_id as string,
        difficulty: s.difficulty as SongStarRecord["difficulty"],
        stars: s.stars as StarRating,
        updated_at: (s.updated_at as string) ?? state.updated_at,
      }));
      return { state, song_stars };
    },
  };
}
