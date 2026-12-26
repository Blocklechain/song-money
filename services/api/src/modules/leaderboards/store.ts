/**
 * Leaderboard + player-profile data access (SPEC §16, §17, §20). All DB IO
 * behind the `LeaderboardStore` seam; `query.ts` is pure and `service.ts` is
 * orchestration. The default Supabase impl uses the service-role client, so
 * MODERATION VISIBILITY is enforced here in code: a row is rankable only when
 * its best submission is NOT flagged (SPEC §16). Reads are batched one query per
 * related table over a capped candidate set (SPEC §20).
 */
import { AppError } from "@songmoney/shared";
import type { Difficulty, Grade, LeaderboardQuery, PlayerProfileStats } from "@songmoney/contracts";
import { db } from "../../db.js";
import type { RankableRow } from "./query.js";
import { isPublished, toRankableRows, type RawLeaderboardEntry, type SongMeta, type SubmissionDetail } from "./visibility.js";

/** Max ranked rows scanned for one leaderboard request (SPEC §20 bound). */
export const LEADERBOARD_CAP = 1000;

/** A player's best result on one chart, for the profile "best entries" list. */
export interface BestEntryRow {
  song_id: string;
  song_title: string;
  difficulty: Difficulty;
  chart_version: number;
  score: number;
  accuracy_pct: number;
  grade: Grade;
  max_combo: number;
  full_combo: boolean;
  perfect_play: boolean;
  achieved_at: string;
}

/** The resolved player behind a public handle + their progression + aggregates. */
export interface ProfileRow {
  user_id: string;
  handle: string;
  joined_at: string | null;
  stats: PlayerProfileStats;
  best_entries: BestEntryRow[];
}

export interface LeaderboardStore {
  /** Resolve the chart version a scope ranks (current, or a pinned version). */
  resolveChartVersion(songId: string, difficulty: Difficulty, version?: number): Promise<number | null>;
  /** Visible, score-desc-ordered rows for the scope (flagged excluded). */
  rankableRows(query: LeaderboardQuery): Promise<RankableRow[]>;
  /** A public player profile by handle, or null if no such player. */
  profileByHandle(handle: string): Promise<ProfileRow | null>;
  /**
   * Apply an admin moderation action to a submission, ATOMICALLY (SPEC §16):
   * flip its `flagged` flag, re-point the (chart,user) leaderboard entry to the
   * user's best NON-flagged submission (next-best fallback — a hidden best no
   * longer vanishes the whole player; a restore re-adds the entry), and write a
   * durable `moderation_actions` audit row. `auditAction` is the stored enum
   * value (`hide_leaderboard_entry` / `restore_leaderboard_entry`). Returns
   * whether the submission existed (false → 404).
   */
  moderateSubmission(
    submissionId: string,
    flagged: boolean,
    actorId: string,
    auditAction: string,
    notes?: string,
  ): Promise<{ exists: boolean }>;
}

interface EntryRow extends RawLeaderboardEntry {
  chart_id: string;
}

async function chartVersionOf(chartId: string): Promise<number | null> {
  const { data, error } = await db().from("song_charts").select("chart_version").eq("id", chartId).maybeSingle();
  if (error) throw AppError.internal(`leaderboard: chart version read failed: ${error.message}`);
  return data ? (data.chart_version as number) : null;
}

export function supabaseLeaderboardStore(): LeaderboardStore {
  return {
    async resolveChartVersion(songId, difficulty, version) {
      let q = db().from("song_charts").select("chart_version").eq("song_id", songId).eq("difficulty", difficulty);
      q = version ? q.eq("chart_version", version) : q.eq("is_current", true);
      const { data, error } = await q.maybeSingle();
      if (error) throw AppError.internal(`leaderboard: chart version resolve failed: ${error.message}`);
      return data ? (data.chart_version as number) : null;
    },

    async rankableRows(query) {
      // 1) The ordered best-per-user entries in scope (capped).
      let q = db()
        .from("leaderboard_entries")
        .select("best_submission_id, user_id, song_id, difficulty, chart_id, best_score")
        .order("best_score", { ascending: false })
        .limit(LEADERBOARD_CAP);

      if (query.scope === "song" && query.song_id) q = q.eq("song_id", query.song_id);
      if (query.scope === "difficulty" && query.song_id && query.difficulty) {
        q = q.eq("song_id", query.song_id).eq("difficulty", query.difficulty);
        if (query.chart_version) {
          // Pin a historic chart version (competitive integrity, SPEC §16).
          const { data: ch, error: chErr } = await db()
            .from("song_charts")
            .select("id")
            .eq("song_id", query.song_id)
            .eq("difficulty", query.difficulty)
            .eq("chart_version", query.chart_version)
            .maybeSingle();
          if (chErr) throw AppError.internal(`leaderboard: pin chart failed: ${chErr.message}`);
          if (!ch) return [];
          q = q.eq("chart_id", ch.id as string);
        }
      }

      const { data, error } = await q;
      if (error) throw AppError.internal(`leaderboard: entries read failed: ${error.message}`);
      const entries = (data ?? []) as EntryRow[];
      if (entries.length === 0) return [];

      // 2) Batch the related tables (SPEC §20): submissions (flagged + detail),
      //    handles, song titles.
      const submissionIds = entries.map((e) => e.best_submission_id);
      const userIds = [...new Set(entries.map((e) => e.user_id))];
      const songIds = [...new Set(entries.map((e) => e.song_id))];

      const [subs, profiles, songs] = await Promise.all([
        db()
          .from("score_submissions")
          .select("id, accuracy, grade, max_combo, full_combo, perfect_play, flagged, created_at")
          .in("id", submissionIds),
        db().from("profiles").select("id, username_display").in("id", userIds),
        db().from("songs").select("id, title, status").in("id", songIds),
      ]);
      if (subs.error) throw AppError.internal(`leaderboard: submissions read failed: ${subs.error.message}`);
      if (profiles.error) throw AppError.internal(`leaderboard: profiles read failed: ${profiles.error.message}`);
      if (songs.error) throw AppError.internal(`leaderboard: songs read failed: ${songs.error.message}`);

      const submissionById = new Map<string, SubmissionDetail>();
      for (const s of subs.data ?? []) {
        submissionById.set(s.id as string, {
          accuracy_pct: Number(s.accuracy),
          grade: s.grade as Grade,
          max_combo: s.max_combo as number,
          full_combo: s.full_combo as boolean,
          perfect_play: s.perfect_play as boolean,
          flagged: s.flagged as boolean,
          created_at: s.created_at as string,
        });
      }
      const handleById = new Map<string, string>();
      for (const p of profiles.data ?? []) handleById.set(p.id as string, p.username_display as string);
      const songById = new Map<string, SongMeta>();
      for (const s of songs.data ?? []) songById.set(s.id as string, { title: s.title as string, status: s.status as string });

      // 3) Assemble, dropping flagged/removed submissions (moderation visibility,
      //    SPEC §16) AND non-published songs (SPEC §8) via the shared pure rule.
      return toRankableRows(entries, { submissionById, handleById, songById });
    },

    async profileByHandle(handle) {
      const { data: profile, error } = await db()
        .from("profiles")
        .select("id, username_display, created_at")
        .eq("username", handle)
        .maybeSingle();
      if (error) throw AppError.internal(`leaderboard: profile read failed: ${error.message}`);
      if (!profile) return null;
      const userId = profile.id as string;

      const [prog, entries, subAgg] = await Promise.all([
        db().from("player_progression").select("xp, level, rank_tier, stars").eq("user_id", userId).maybeSingle(),
        db()
          .from("leaderboard_entries")
          .select("song_id, difficulty, chart_id, best_score, best_submission_id")
          .eq("user_id", userId)
          .order("best_score", { ascending: false })
          .limit(50),
        db()
          .from("score_submissions")
          .select("full_combo, perfect_play, flagged")
          .eq("user_id", userId)
          .limit(5000),
      ]);
      if (prog.error) throw AppError.internal(`leaderboard: progression read failed: ${prog.error.message}`);
      if (entries.error) throw AppError.internal(`leaderboard: entries read failed: ${entries.error.message}`);
      if (subAgg.error) throw AppError.internal(`leaderboard: submissions agg failed: ${subAgg.error.message}`);

      const allSubs = (subAgg.data ?? []) as { full_combo: boolean; perfect_play: boolean; flagged: boolean }[];
      const visibleSubs = allSubs.filter((s) => !s.flagged);

      const stats: PlayerProfileStats = {
        total_plays: allSubs.length,
        ranked_submissions: visibleSubs.length,
        full_combos: visibleSubs.filter((s) => s.full_combo).length,
        perfect_plays: visibleSubs.filter((s) => s.perfect_play).length,
        best_grade: null,
        avg_accuracy: null,
        rank_tier: (prog.data?.rank_tier as PlayerProfileStats["rank_tier"]) ?? "rookie",
        level: (prog.data?.level as number) ?? 1,
        xp: (prog.data?.xp as number) ?? 0,
        stars: (prog.data?.stars as number) ?? 0,
      };

      // Best entries: resolve chart versions + titles + submission detail.
      const entryRows = (entries.data ?? []) as {
        song_id: string;
        difficulty: Difficulty;
        chart_id: string;
        best_score: number;
        best_submission_id: string;
      }[];
      const bestEntries: BestEntryRow[] = [];
      if (entryRows.length > 0) {
        const subIds = entryRows.map((e) => e.best_submission_id);
        const sIds = [...new Set(entryRows.map((e) => e.song_id))];
        const [subs, songs] = await Promise.all([
          db()
            .from("score_submissions")
            .select("id, accuracy, grade, max_combo, full_combo, perfect_play, flagged, created_at")
            .in("id", subIds),
          db().from("songs").select("id, title, status").in("id", sIds),
        ]);
        if (subs.error) throw AppError.internal(`leaderboard: best subs read failed: ${subs.error.message}`);
        if (songs.error) throw AppError.internal(`leaderboard: best songs read failed: ${songs.error.message}`);
        const subMap = new Map<string, SubmissionDetail>();
        for (const s of subs.data ?? []) {
          subMap.set(s.id as string, {
            accuracy_pct: Number(s.accuracy),
            grade: s.grade as Grade,
            max_combo: s.max_combo as number,
            full_combo: s.full_combo as boolean,
            perfect_play: s.perfect_play as boolean,
            flagged: s.flagged as boolean,
            created_at: s.created_at as string,
          });
        }
        const songMap = new Map<string, SongMeta>();
        for (const s of songs.data ?? []) songMap.set(s.id as string, { title: s.title as string, status: s.status as string });
        for (const e of entryRows) {
          const d = subMap.get(e.best_submission_id);
          if (!d || d.flagged) continue;
          // Hide best entries on non-published songs too (SPEC §8 / §16).
          const song = songMap.get(e.song_id);
          if (!isPublished(song?.status)) continue;
          const cv = await chartVersionOf(e.chart_id);
          bestEntries.push({
            song_id: e.song_id,
            song_title: song?.title ?? "Unknown",
            difficulty: e.difficulty,
            chart_version: cv ?? 1,
            score: Number(e.best_score),
            accuracy_pct: d.accuracy_pct,
            grade: d.grade,
            max_combo: d.max_combo,
            full_combo: d.full_combo,
            perfect_play: d.perfect_play,
            achieved_at: d.created_at,
          });
        }
      }

      return {
        user_id: userId,
        handle: profile.username_display as string,
        joined_at: (profile.created_at as string) ?? null,
        stats,
        best_entries: bestEntries,
      };
    },

    async moderateSubmission(submissionId, flagged, actorId, auditAction, notes) {
      // One SECURITY DEFINER RPC does the flag flip + next-best re-point + durable
      // audit row in a single transaction (supabase/migrations/0007_leaderboards.sql),
      // so the visibility change and its audit can never split.
      const { data, error } = await db().rpc("moderate_leaderboard_submission", {
        p_submission_id: submissionId,
        p_flagged: flagged,
        p_actor_id: actorId,
        p_action: auditAction,
        p_notes: notes ?? null,
      });
      if (error) throw AppError.internal(`leaderboard: moderation update failed: ${error.message}`);
      const row = (data ?? {}) as { exists?: boolean };
      return { exists: Boolean(row.exists) };
    },
  };
}
