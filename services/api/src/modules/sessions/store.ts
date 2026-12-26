/**
 * Ranked-session data access (SPEC §16, §17). All DB IO for the `sessions`
 * module lives behind the `SessionStore` seam so `service.ts` holds only
 * orchestration and `binding.ts` stays pure + unit-tested with a fake store.
 *
 * The default `supabaseSessionStore` uses the service-role client (bypasses
 * RLS), so it re-enforces the public gate itself: a ranked session may only be
 * opened against the CURRENT published chart of a published, non-suspended song.
 */
import { AppError } from "@songmoney/shared";
import type { Difficulty } from "@songmoney/contracts";
import { db } from "../../db.js";

/** The current published chart a ranked session can bind to (version binding). */
export interface CurrentChart {
  chart_id: string;
  chart_version: number;
  content_hash: string;
  note_count: number;
  max_score: number;
  /** The owning artist id (for the `play_start` analytics producer); may be null. */
  artist_id?: string | null;
}

/** A persisted gameplay-session row (the fields the module reads back). */
export interface SessionRow {
  id: string;
  user_id: string;
  song_id: string;
  chart_id: string;
  difficulty: Difficulty;
  status: "open" | "submitted" | "invalid";
  started_at: string;
  ranked: boolean;
}

/** The seed written when opening a session (after binding resolves the chart). */
export interface SessionSeed {
  user_id: string;
  song_id: string;
  chart_id: string;
  difficulty: Difficulty;
}

/** The session module's data port. Tests inject an in-memory fake. */
export interface SessionStore {
  /** The current published chart for a visible song + difficulty, else null. */
  currentPublishedChart(songId: string, difficulty: Difficulty): Promise<CurrentChart | null>;
  /** The specific chart a session was pinned to, by id (for read-back). */
  chartById(chartId: string): Promise<CurrentChart | null>;
  /** Insert a new open, ranked session; returns the created row. */
  insertSession(seed: SessionSeed): Promise<SessionRow>;
  /** Read one session by id (ownership checked by the caller). */
  getSession(sessionId: string): Promise<SessionRow | null>;
}

const CHART_SELECT = "id, chart_version, content_hash, note_count, max_score";

export function supabaseSessionStore(): SessionStore {
  return {
    async currentPublishedChart(songId, difficulty) {
      // The song must be published and its artist not suspended (ranked play is
      // only on live charts). Join enforces visibility at the DB.
      const { data: song, error: songErr } = await db()
        .from("songs")
        .select("id, status, artist_id, artist_profiles!inner(suspended)")
        .eq("id", songId)
        .eq("status", "published")
        .eq("artist_profiles.suspended", false)
        .maybeSingle();
      if (songErr) throw AppError.internal(`session: song read failed: ${songErr.message}`);
      if (!song) return null;

      const { data, error } = await db()
        .from("song_charts")
        .select(CHART_SELECT)
        .eq("song_id", songId)
        .eq("difficulty", difficulty)
        .eq("is_current", true)
        .maybeSingle();
      if (error) throw AppError.internal(`session: chart read failed: ${error.message}`);
      if (!data) return null;
      return {
        chart_id: data.id as string,
        chart_version: data.chart_version as number,
        content_hash: data.content_hash as string,
        note_count: data.note_count as number,
        max_score: Number(data.max_score),
        artist_id: (song as { artist_id?: string | null }).artist_id ?? null,
      };
    },

    async chartById(chartId) {
      const { data, error } = await db()
        .from("song_charts")
        .select(CHART_SELECT)
        .eq("id", chartId)
        .maybeSingle();
      if (error) throw AppError.internal(`session: chart-by-id read failed: ${error.message}`);
      if (!data) return null;
      return {
        chart_id: data.id as string,
        chart_version: data.chart_version as number,
        content_hash: data.content_hash as string,
        note_count: data.note_count as number,
        max_score: Number(data.max_score),
      };
    },

    async insertSession(seed) {
      const { data, error } = await db()
        .from("gameplay_sessions")
        .insert({
          user_id: seed.user_id,
          song_id: seed.song_id,
          chart_id: seed.chart_id,
          difficulty: seed.difficulty,
          ranked: true,
          status: "open",
        })
        .select("id, user_id, song_id, chart_id, difficulty, status, started_at, ranked")
        .single();
      if (error || !data) throw AppError.internal(`session: insert failed: ${error?.message}`);
      return data as SessionRow;
    },

    async getSession(sessionId) {
      const { data, error } = await db()
        .from("gameplay_sessions")
        .select("id, user_id, song_id, chart_id, difficulty, status, started_at, ranked")
        .eq("id", sessionId)
        .maybeSingle();
      if (error) throw AppError.internal(`session: read failed: ${error.message}`);
      return (data as SessionRow | null) ?? null;
    },
  };
}
