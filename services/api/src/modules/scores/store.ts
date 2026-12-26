/**
 * Score-submission data access (SPEC §16, §17). All DB IO behind the
 * `ScoreStore` seam. The chart used for recompute is loaded SERVER-SIDE from
 * `song_charts.notes` (the published chart bound to the session) — never from
 * the client. `service.ts` holds orchestration; `submission.ts` holds pure
 * decisions; `recompute.ts` holds the pure scoring.
 */
import { AppError } from "@songmoney/shared";
import { Chart, type Difficulty, type Grade, type JudgmentCounts } from "@songmoney/contracts";
import { db } from "../../db.js";

/**
 * True when a Supabase/PostgREST error means the RPC function does not exist yet
 * (the `submit_score` migration has not been applied). PostgREST uses PGRST202
 * for an unresolved function; the message heuristics cover direct PG errors.
 */
function isMissingFunction(error: { code?: string; message?: string }): boolean {
  if (error.code === "PGRST202") return true;
  const msg = (error.message ?? "").toLowerCase();
  return msg.includes("could not find the function") || msg.includes("does not exist");
}

/** The session a submission is made against (owner + state gate). */
export interface SubmissionSession {
  id: string;
  user_id: string;
  song_id: string;
  chart_id: string;
  difficulty: Difficulty;
  status: "open" | "submitted" | "invalid";
}

/** A previously-recorded submission, for idempotent dedupe responses. */
export interface ExistingSubmission {
  id: string;
  score: number;
  accuracy_pct: number;
  grade: Grade;
  max_combo: number;
  full_combo: boolean;
  perfect_play: boolean;
  judgment_counts: JudgmentCounts;
  flagged: boolean;
  created_at: string;
}

/** Everything the atomic commit needs (the authoritative recomputed values). */
export interface CommitInput {
  session: SubmissionSession;
  score: number;
  /** DB percentage form (0..100, 2 dp) of the canonical 0..1 accuracy. */
  accuracy_pct: number;
  grade: Grade;
  max_combo: number;
  full_combo: boolean;
  perfect_play: boolean;
  judgment_counts: JudgmentCounts;
  flagged: boolean;
}

/** The persisted submission + its leaderboard disposition. */
export interface CommittedSubmission {
  submission_id: string;
  created_at: string;
  /** 1-based chart rank when accepted + a personal best; null otherwise. */
  rank: number | null;
  personal_best: boolean;
}

/** Read model for the public shareable result card. */
export interface ShareableRow {
  submission_id: string;
  song_id: string;
  song_title: string;
  artist_name: string;
  difficulty: Difficulty;
  chart_version: number;
  user_handle: string;
  score: number;
  accuracy_pct: number;
  grade: Grade;
  max_combo: number;
  full_combo: boolean;
  perfect_play: boolean;
  flagged: boolean;
  achieved_at: string;
}

/** Loosely-typed embedded shape returned by the shareable nested select. */
interface ShareRaw {
  id: string;
  song_id: string;
  score: number | string;
  accuracy: number | string;
  max_combo: number;
  grade: Grade;
  full_combo: boolean;
  perfect_play: boolean;
  flagged: boolean;
  created_at: string;
  songs:
    | { title: string; status: string; artist_profiles: { display_name: string } | { display_name: string }[] }
    | { title: string; status: string; artist_profiles: { display_name: string } | { display_name: string }[] }[]
    | null;
  song_charts: { chart_version: number; difficulty: Difficulty } | { chart_version: number; difficulty: Difficulty }[] | null;
  profiles: { username_display: string } | { username_display: string }[] | null;
}

export interface ScoreStore {
  getSession(sessionId: string): Promise<SubmissionSession | null>;
  /** Load + validate the full published chart bound to the session. */
  loadChart(chartId: string): Promise<Chart>;
  /** The existing submission for a session, if any (dedupe). */
  existingSubmission(sessionId: string): Promise<ExistingSubmission | null>;
  /** Atomically persist the submission, upsert the best entry, mark the session. */
  commitSubmission(input: CommitInput): Promise<CommittedSubmission>;
  /**
   * The `artist_profiles.id` that owns a song (for the progression award event,
   * SPEC §9/§16). Null when the song is missing — the award is then skipped (the
   * committed score still stands). Not on the hot competitive path.
   */
  loadSongArtist(songId: string): Promise<string | null>;
  /** Read model for GET /scores/:id/share (null when not shareable). */
  getShareable(submissionId: string): Promise<ShareableRow | null>;
  /**
   * True when the user has a PRIOR accepted (non-flagged) submission of the song
   * other than `excludeSubmissionId` (drives the `repeat_play` analytics producer,
   * SPEC §12 / PHASE6 §1). Optional: a fake store may omit it (treated as false).
   */
  hasPriorAcceptedPlay?(userId: string, songId: string, excludeSubmissionId: string): Promise<boolean>;
}

export function supabaseScoreStore(): ScoreStore {
  return {
    async getSession(sessionId) {
      const { data, error } = await db()
        .from("gameplay_sessions")
        .select("id, user_id, song_id, chart_id, difficulty, status")
        .eq("id", sessionId)
        .maybeSingle();
      if (error) throw AppError.internal(`scores: session read failed: ${error.message}`);
      return (data as SubmissionSession | null) ?? null;
    },

    async loadChart(chartId) {
      const { data, error } = await db()
        .from("song_charts")
        .select(
          "id, song_id, difficulty, algorithm_version, chart_version, audio_duration_ms, offset_ms, lanes, max_score, note_count, content_hash, notes",
        )
        .eq("id", chartId)
        .maybeSingle();
      if (error) throw AppError.internal(`scores: chart read failed: ${error.message}`);
      if (!data) throw AppError.notFound("Chart not found for session");
      // Validate against the canonical Chart schema so recompute only ever sees a
      // well-formed, published chart (SPEC §6 validity rules).
      const parsed = Chart.safeParse({
        chart_id: data.id,
        song_id: data.song_id,
        difficulty: data.difficulty,
        algorithm_version: data.algorithm_version,
        chart_version: data.chart_version,
        audio_duration_ms: data.audio_duration_ms,
        offset_ms: data.offset_ms,
        lanes: data.lanes,
        max_score: Number(data.max_score),
        note_count: data.note_count,
        content_hash: data.content_hash,
        notes: data.notes,
      });
      if (!parsed.success) {
        throw AppError.internal(`scores: stored chart is invalid: ${parsed.error.message}`);
      }
      return parsed.data;
    },

    async existingSubmission(sessionId) {
      const { data, error } = await db()
        .from("score_submissions")
        .select("id, score, accuracy, max_combo, grade, full_combo, perfect_play, judgment_counts, flagged, created_at")
        .eq("session_id", sessionId)
        .maybeSingle();
      if (error) throw AppError.internal(`scores: dedupe read failed: ${error.message}`);
      if (!data) return null;
      return {
        id: data.id as string,
        score: Number(data.score),
        accuracy_pct: Number(data.accuracy),
        grade: data.grade as Grade,
        max_combo: data.max_combo as number,
        full_combo: data.full_combo as boolean,
        perfect_play: data.perfect_play as boolean,
        judgment_counts: data.judgment_counts as JudgmentCounts,
        flagged: data.flagged as boolean,
        created_at: data.created_at as string,
      };
    },

    async commitSubmission(input) {
      // ATOMIC COMPETITIVE WRITE — insert score_submissions (unique session_id),
      // upsert leaderboard_entries (best per chart/user), flip gameplay_sessions
      // to 'submitted', and compute the 1-based chart rank, all in ONE
      // transaction so a crash never leaves a half-recorded best (SPEC §16).
      //
      // This spans multiple tables with a uniqueness race, so like the economy
      // spends (supabase/migrations/0006_economy_rpcs.sql) it is a single
      // SECURITY DEFINER Postgres function invoked by the service-role API. The
      // `submit_score` RPC itself is a cross-cutting MIGRATION owned by the DB
      // agent (rootLevelNeed #1, docs/LEADERBOARDS.md §8.1); this store wires the
      // call to its documented contract:
      //
      //   submit_score(
      //     p_session_id uuid, p_user_id uuid, p_song_id uuid, p_chart_id uuid,
      //     p_difficulty text, p_score bigint, p_accuracy numeric(5,2),
      //     p_max_combo int, p_grade text, p_full_combo bool, p_perfect_play bool,
      //     p_judgment_counts jsonb, p_flagged bool)
      //   -> jsonb { submission_id uuid, created_at timestamptz,
      //             rank int|null, personal_best bool }
      //
      // Contract: inserts score_submissions (UNIQUE session_id is the dedupe
      // backstop), flips the session to 'submitted', and — for a non-flagged
      // result — upserts the best-per-(chart,user) leaderboard_entries row and
      // returns the 1-based rank + whether it beat the player's prior best. A
      // flagged result is recorded but never improves a ranking row.
      const s = input.session;
      const { data, error } = await db().rpc("submit_score", {
        p_session_id: s.id,
        p_user_id: s.user_id,
        p_song_id: s.song_id,
        p_chart_id: s.chart_id,
        p_difficulty: s.difficulty,
        p_score: input.score,
        p_accuracy: input.accuracy_pct,
        p_max_combo: input.max_combo,
        p_grade: input.grade,
        p_full_combo: input.full_combo,
        p_perfect_play: input.perfect_play,
        p_judgment_counts: input.judgment_counts,
        p_flagged: input.flagged,
      });
      if (error) {
        // Until the migration lands PostgREST reports the function as missing
        // (PGRST202 / "Could not find the function"). Surface the rootLevelNeed
        // clearly rather than a raw driver error.
        if (isMissingFunction(error)) {
          throw AppError.internal(
            "scores.commitSubmission: the submit_score RPC migration has not been applied (rootLevelNeed #1, docs/LEADERBOARDS.md §8.1)",
          );
        }
        throw AppError.internal(`scores: submit failed: ${error.message}`);
      }
      const row = (data ?? {}) as {
        submission_id?: string;
        created_at?: string;
        rank?: number | null;
        personal_best?: boolean;
      };
      if (!row.submission_id || !row.created_at) {
        throw AppError.internal("scores: submit_score returned an unexpected shape");
      }
      return {
        submission_id: row.submission_id,
        created_at: row.created_at,
        rank: row.rank ?? null,
        personal_best: row.personal_best ?? false,
      };
    },

    async loadSongArtist(songId) {
      const { data, error } = await db()
        .from("songs")
        .select("artist_id")
        .eq("id", songId)
        .maybeSingle();
      if (error) throw AppError.internal(`scores: song artist read failed: ${error.message}`);
      return (data?.artist_id as string | undefined) ?? null;
    },

    async hasPriorAcceptedPlay(userId, songId, excludeSubmissionId) {
      const { data, error } = await db()
        .from("score_submissions")
        .select("id")
        .eq("user_id", userId)
        .eq("song_id", songId)
        .eq("flagged", false)
        .neq("id", excludeSubmissionId)
        .limit(1);
      if (error) throw AppError.internal(`scores: repeat-play read failed: ${error.message}`);
      return (data ?? []).length > 0;
    },

    async getShareable(submissionId) {
      const { data, error } = await db()
        .from("score_submissions")
        .select(
          "id, song_id, score, accuracy, max_combo, grade, full_combo, perfect_play, flagged, created_at, " +
            "songs!inner(title, status, artist_profiles!inner(display_name)), " +
            "song_charts!inner(chart_version, difficulty), " +
            "profiles!inner(username_display)",
        )
        .eq("id", submissionId)
        .maybeSingle();
      if (error) throw AppError.internal(`scores: shareable read failed: ${error.message}`);
      if (!data) return null;
      // supabase-js types embedded rows loosely; narrow via a local shape.
      const row = data as unknown as ShareRaw;
      const song = Array.isArray(row.songs) ? row.songs[0] : row.songs;
      if (!song || song.status !== "published") return null;
      const artist = Array.isArray(song.artist_profiles) ? song.artist_profiles[0] : song.artist_profiles;
      const chart = Array.isArray(row.song_charts) ? row.song_charts[0] : row.song_charts;
      const profile = Array.isArray(row.profiles) ? row.profiles[0] : row.profiles;
      if (!chart || !profile || !artist) return null;
      return {
        submission_id: row.id,
        song_id: row.song_id,
        song_title: song.title,
        artist_name: artist.display_name,
        difficulty: chart.difficulty,
        chart_version: chart.chart_version,
        user_handle: profile.username_display,
        score: Number(row.score),
        accuracy_pct: Number(row.accuracy),
        grade: row.grade,
        max_combo: row.max_combo,
        full_combo: row.full_combo,
        perfect_play: row.perfect_play,
        flagged: row.flagged,
        achieved_at: row.created_at,
      };
    },
  };
}
