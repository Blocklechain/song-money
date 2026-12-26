/**
 * IN-MEMORY Phase-4 store doubles for the acceptance e2e (SPEC §16, §23).
 *
 * These implement the SessionStore / ScoreStore / LeaderboardStore seams
 * (services/api/src/modules/{sessions,scores,leaderboards}/store.ts) over a
 * single shared in-memory dataset, so the acceptance test drives the REAL
 * service orchestration + REAL pure logic (session binding, the canonical
 * recompute, the suspicious/mismatch disposition, ranking/pagination, moderation
 * visibility) with no Postgres. The visibility rule reuses the SAME pure
 * `toRankableRows` the production Supabase store uses (visibility.ts), so the
 * tested read path is the production read path.
 *
 * `commitSubmission` faithfully mirrors the atomic `submit_score` RPC contract
 * documented in docs/LEADERBOARDS.md §8 rootLevelNeed #1 (insert the submission
 * under a UNIQUE session_id, upsert the best leaderboard_entries row for
 * (user, chart) from an ACCEPTED submission only, flip the session to
 * `submitted`, and return the 1-based chart rank + personal_best). When that
 * migration lands, the same acceptance test should pass against real Postgres.
 *
 * This is a clearly-labeled DEVELOPMENT adapter for tests — not a silent
 * substitute for production behavior (SPEC §24).
 */
import { randomUUID } from "node:crypto";
import { AppError } from "@songmoney/shared";
import type { Chart, Difficulty, Grade, JudgmentCounts, LeaderboardQuery, PlayerProfileStats } from "@songmoney/contracts";
import type { CurrentChart, SessionRow, SessionSeed, SessionStore } from "../../src/modules/sessions/store.js";
import type {
  CommitInput,
  CommittedSubmission,
  ExistingSubmission,
  ScoreStore,
  ShareableRow,
  SubmissionSession,
} from "../../src/modules/scores/store.js";
import type { BestEntryRow, LeaderboardStore, ProfileRow } from "../../src/modules/leaderboards/store.js";
import type { RankableRow } from "../../src/modules/leaderboards/query.js";
import { toRankableRows, type RawLeaderboardEntry, type SongMeta, type SubmissionDetail } from "../../src/modules/leaderboards/visibility.js";

// --- row shapes ---------------------------------------------------------------

export interface SongRecord {
  id: string;
  title: string;
  status: string;          // "published" | "processing" | ...
  artist_name: string;
  artist_suspended: boolean;
}

export interface ChartRecord {
  chart: Chart;            // the full validated chart (notes, max_score, …)
  is_current: boolean;
}

export interface ProfileRecord {
  id: string;
  username: string;        // lookup handle
  username_display: string;
  created_at: string | null;
  progression?: { xp: number; level: number; rank_tier: PlayerProfileStats["rank_tier"]; stars: number };
}

export interface SessionRecord {
  id: string;
  user_id: string;
  song_id: string;
  chart_id: string;
  difficulty: Difficulty;
  status: "open" | "submitted" | "invalid";
  started_at: string;
  ranked: boolean;
}

export interface SubmissionRecord {
  id: string;
  session_id: string;
  user_id: string;
  song_id: string;
  chart_id: string;
  difficulty: Difficulty;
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

export interface EntryRecord {
  user_id: string;
  song_id: string;
  chart_id: string;
  difficulty: Difficulty;
  best_score: number;
  best_submission_id: string;
}

/** The shared dataset backing all three stores. */
export class InMemoryDb {
  songs = new Map<string, SongRecord>();
  charts = new Map<string, ChartRecord>();       // keyed by chart.chart_id
  profiles = new Map<string, ProfileRecord>();   // keyed by user id
  sessions = new Map<string, SessionRecord>();
  submissions = new Map<string, SubmissionRecord>();      // keyed by id
  submissionBySession = new Map<string, string>();        // session_id -> submission id
  entries: EntryRecord[] = [];
  moderationActions: {
    actor_id: string;
    action: string;
    target_type: string;
    target_id: string;
    notes: string | null;
  }[] = [];
  private _clock = 0;

  /** Monotonic, unique ISO timestamps so ordering is deterministic in tests. */
  now(): string {
    this._clock += 1000;
    return new Date(Date.UTC(2026, 0, 1) + this._clock).toISOString();
  }

  addSong(rec: SongRecord): void {
    this.songs.set(rec.id, rec);
  }
  addChart(chart: Chart, isCurrent = true): void {
    this.charts.set(chart.chart_id, { chart, is_current: isCurrent });
  }
  addProfile(rec: ProfileRecord): void {
    this.profiles.set(rec.id, rec);
  }

  currentChartFor(songId: string, difficulty: Difficulty): ChartRecord | null {
    for (const c of this.charts.values()) {
      if (c.chart.song_id === songId && c.chart.difficulty === difficulty && c.is_current) return c;
    }
    return null;
  }

  toCurrentChart(c: ChartRecord): CurrentChart {
    return {
      chart_id: c.chart.chart_id,
      chart_version: c.chart.chart_version,
      content_hash: c.chart.content_hash,
      note_count: c.chart.note_count,
      max_score: c.chart.max_score,
    };
  }
}

// --- SessionStore -------------------------------------------------------------

export function inMemorySessionStore(dbRef: InMemoryDb): SessionStore {
  return {
    async currentPublishedChart(songId, difficulty) {
      const song = dbRef.songs.get(songId);
      // Ranked play only on a published, non-suspended song (mirrors the join).
      if (!song || song.status !== "published" || song.artist_suspended) return null;
      const c = dbRef.currentChartFor(songId, difficulty);
      return c ? dbRef.toCurrentChart(c) : null;
    },
    async chartById(chartId) {
      const c = dbRef.charts.get(chartId);
      return c ? dbRef.toCurrentChart(c) : null;
    },
    async insertSession(seed: SessionSeed) {
      const row: SessionRecord = {
        id: randomUUID(),
        user_id: seed.user_id,
        song_id: seed.song_id,
        chart_id: seed.chart_id,
        difficulty: seed.difficulty,
        status: "open",
        started_at: dbRef.now(),
        ranked: true,
      };
      dbRef.sessions.set(row.id, row);
      return { ...row } as SessionRow;
    },
    async getSession(sessionId) {
      const row = dbRef.sessions.get(sessionId);
      return row ? ({ ...row } as SessionRow) : null;
    },
  };
}

// --- ScoreStore ---------------------------------------------------------------

export function inMemoryScoreStore(dbRef: InMemoryDb): ScoreStore {
  return {
    async getSession(sessionId): Promise<SubmissionSession | null> {
      const s = dbRef.sessions.get(sessionId);
      if (!s) return null;
      return {
        id: s.id,
        user_id: s.user_id,
        song_id: s.song_id,
        chart_id: s.chart_id,
        difficulty: s.difficulty,
        status: s.status,
      };
    },
    async loadChart(chartId): Promise<Chart> {
      const c = dbRef.charts.get(chartId);
      if (!c) throw AppError.notFound("Chart not found for session");
      return c.chart;
    },
    async existingSubmission(sessionId): Promise<ExistingSubmission | null> {
      const id = dbRef.submissionBySession.get(sessionId);
      if (!id) return null;
      const s = dbRef.submissions.get(id)!;
      return {
        id: s.id,
        score: s.score,
        accuracy_pct: s.accuracy_pct,
        grade: s.grade,
        max_combo: s.max_combo,
        full_combo: s.full_combo,
        perfect_play: s.perfect_play,
        judgment_counts: s.judgment_counts,
        flagged: s.flagged,
        created_at: s.created_at,
      };
    },
    async commitSubmission(input: CommitInput): Promise<CommittedSubmission> {
      // UNIQUE(session_id) backstop — the service dedupes first, but mirror the DB.
      if (dbRef.submissionBySession.has(input.session.id)) {
        throw AppError.conflict("A submission already exists for this session");
      }
      const createdAt = dbRef.now();
      const sub: SubmissionRecord = {
        id: randomUUID(),
        session_id: input.session.id,
        user_id: input.session.user_id,
        song_id: input.session.song_id,
        chart_id: input.session.chart_id,
        difficulty: input.session.difficulty,
        score: input.score,
        accuracy_pct: input.accuracy_pct,
        grade: input.grade,
        max_combo: input.max_combo,
        full_combo: input.full_combo,
        perfect_play: input.perfect_play,
        judgment_counts: input.judgment_counts,
        flagged: input.flagged,
        created_at: createdAt,
      };
      dbRef.submissions.set(sub.id, sub);
      dbRef.submissionBySession.set(sub.session_id, sub.id);

      // Flip the session to submitted (one allowed submission).
      const session = dbRef.sessions.get(input.session.id);
      if (session) session.status = "submitted";

      let personalBest = false;
      // Only an ACCEPTED (non-flagged) submission becomes the ranked best — a
      // flagged one is recorded but never ranked (docs/LEADERBOARDS.md §6).
      if (!input.flagged) {
        const existing = dbRef.entries.find(
          (e) => e.user_id === sub.user_id && e.chart_id === sub.chart_id,
        );
        if (!existing) {
          dbRef.entries.push({
            user_id: sub.user_id,
            song_id: sub.song_id,
            chart_id: sub.chart_id,
            difficulty: sub.difficulty,
            best_score: sub.score,
            best_submission_id: sub.id,
          });
          personalBest = true;
        } else if (sub.score > existing.best_score) {
          existing.best_score = sub.score;
          existing.best_submission_id = sub.id;
          personalBest = true;
        }
      }

      // 1-based chart rank among VISIBLE (accepted, published) entries.
      let rank: number | null = null;
      if (!input.flagged) {
        const visible = dbRef.entries
          .filter((e) => e.chart_id === sub.chart_id)
          .filter((e) => {
            const best = dbRef.submissions.get(e.best_submission_id);
            if (!best || best.flagged) return false;
            const song = dbRef.songs.get(e.song_id);
            return song?.status === "published";
          })
          .sort((a, b) => b.best_score - a.best_score);
        const idx = visible.findIndex((e) => e.user_id === sub.user_id);
        rank = idx >= 0 ? idx + 1 : null;
      }

      return { submission_id: sub.id, created_at: createdAt, rank, personal_best: personalBest };
    },
    async loadSongArtist(_songId: string): Promise<string | null> {
      // The Phase-4 in-memory song record models no artist id (progression is a
      // Phase-5 concern); returning null makes submitScore skip the award here.
      return null;
    },
    async getShareable(submissionId): Promise<ShareableRow | null> {
      const s = dbRef.submissions.get(submissionId);
      if (!s) return null;
      const song = dbRef.songs.get(s.song_id);
      if (!song || song.status !== "published") return null;
      const chart = dbRef.charts.get(s.chart_id);
      const profile = dbRef.profiles.get(s.user_id);
      if (!chart || !profile) return null;
      return {
        submission_id: s.id,
        song_id: s.song_id,
        song_title: song.title,
        artist_name: song.artist_name,
        difficulty: chart.chart.difficulty,
        chart_version: chart.chart.chart_version,
        user_handle: profile.username_display,
        score: s.score,
        accuracy_pct: s.accuracy_pct,
        grade: s.grade,
        max_combo: s.max_combo,
        full_combo: s.full_combo,
        perfect_play: s.perfect_play,
        flagged: s.flagged,
        achieved_at: s.created_at,
      };
    },
  };
}

// --- LeaderboardStore ---------------------------------------------------------

export function inMemoryLeaderboardStore(dbRef: InMemoryDb): LeaderboardStore {
  return {
    async resolveChartVersion(songId, difficulty, version) {
      for (const c of dbRef.charts.values()) {
        if (c.chart.song_id !== songId || c.chart.difficulty !== difficulty) continue;
        if (version != null) {
          if (c.chart.chart_version === version) return c.chart.chart_version;
        } else if (c.is_current) {
          return c.chart.chart_version;
        }
      }
      return null;
    },

    async rankableRows(query: LeaderboardQuery): Promise<RankableRow[]> {
      // 1) best-per-user entries in scope, ordered best-score first (mirrors the
      //    DB order + LEADERBOARD_CAP; the dataset here is tiny).
      let scoped = [...dbRef.entries];
      if (query.scope === "song" && query.song_id) {
        scoped = scoped.filter((e) => e.song_id === query.song_id);
      }
      if (query.scope === "difficulty" && query.song_id && query.difficulty) {
        scoped = scoped.filter((e) => e.song_id === query.song_id && e.difficulty === query.difficulty);
        if (query.chart_version) {
          const ch = [...dbRef.charts.values()].find(
            (c) =>
              c.chart.song_id === query.song_id &&
              c.chart.difficulty === query.difficulty &&
              c.chart.chart_version === query.chart_version,
          );
          if (!ch) return [];
          scoped = scoped.filter((e) => e.chart_id === ch.chart.chart_id);
        }
      }
      scoped.sort((a, b) => b.best_score - a.best_score);

      // 2) side-tables, then the SAME pure visibility assembly the prod store uses.
      const entries: RawLeaderboardEntry[] = scoped.map((e) => ({
        user_id: e.user_id,
        song_id: e.song_id,
        difficulty: e.difficulty,
        best_submission_id: e.best_submission_id,
        best_score: e.best_score,
      }));
      const submissionById = new Map<string, SubmissionDetail>();
      for (const e of scoped) {
        const s = dbRef.submissions.get(e.best_submission_id);
        if (!s) continue;
        submissionById.set(e.best_submission_id, {
          accuracy_pct: s.accuracy_pct,
          grade: s.grade,
          max_combo: s.max_combo,
          full_combo: s.full_combo,
          perfect_play: s.perfect_play,
          flagged: s.flagged,
          created_at: s.created_at,
        });
      }
      const handleById = new Map<string, string>();
      const songById = new Map<string, SongMeta>();
      for (const e of scoped) {
        const p = dbRef.profiles.get(e.user_id);
        if (p) handleById.set(e.user_id, p.username_display);
        const song = dbRef.songs.get(e.song_id);
        if (song) songById.set(e.song_id, { title: song.title, status: song.status });
      }
      return toRankableRows(entries, { submissionById, handleById, songById });
    },

    async profileByHandle(handle): Promise<ProfileRow | null> {
      const profile = [...dbRef.profiles.values()].find((p) => p.username === handle);
      if (!profile) return null;
      const userId = profile.id;
      const allSubs = [...dbRef.submissions.values()].filter((s) => s.user_id === userId);
      const visible = allSubs.filter((s) => !s.flagged);
      const stats: PlayerProfileStats = {
        total_plays: allSubs.length,
        ranked_submissions: visible.length,
        full_combos: visible.filter((s) => s.full_combo).length,
        perfect_plays: visible.filter((s) => s.perfect_play).length,
        best_grade: null,
        avg_accuracy: null,
        rank_tier: profile.progression?.rank_tier ?? "rookie",
        level: profile.progression?.level ?? 1,
        xp: profile.progression?.xp ?? 0,
        stars: profile.progression?.stars ?? 0,
      };
      const best_entries: BestEntryRow[] = [];
      for (const e of dbRef.entries
        .filter((e) => e.user_id === userId)
        .sort((a, b) => b.best_score - a.best_score)) {
        const s = dbRef.submissions.get(e.best_submission_id);
        if (!s || s.flagged) continue;
        const song = dbRef.songs.get(e.song_id);
        if (!song || song.status !== "published") continue;
        const chart = dbRef.charts.get(e.chart_id);
        best_entries.push({
          song_id: e.song_id,
          song_title: song.title,
          difficulty: e.difficulty,
          chart_version: chart?.chart.chart_version ?? 1,
          score: e.best_score,
          accuracy_pct: s.accuracy_pct,
          grade: s.grade,
          max_combo: s.max_combo,
          full_combo: s.full_combo,
          perfect_play: s.perfect_play,
          achieved_at: s.created_at,
        });
      }
      return {
        user_id: userId,
        handle: profile.username_display,
        joined_at: profile.created_at,
        stats,
        best_entries,
      };
    },

    async moderateSubmission(submissionId, flagged, actorId, auditAction, notes): Promise<{ exists: boolean }> {
      const s = dbRef.submissions.get(submissionId);
      if (!s) return { exists: false };
      s.flagged = flagged;

      // Mirror the 0007 RPC: re-point the (chart,user) entry to the best
      // NON-FLAGGED submission (next-best fallback), or drop it if none remain.
      const best = [...dbRef.submissions.values()]
        .filter((x) => x.chart_id === s.chart_id && x.user_id === s.user_id && !x.flagged)
        .sort((a, b) => b.score - a.score || a.created_at.localeCompare(b.created_at))[0];
      const idx = dbRef.entries.findIndex((e) => e.chart_id === s.chart_id && e.user_id === s.user_id);
      if (!best) {
        if (idx >= 0) dbRef.entries.splice(idx, 1);
      } else if (idx >= 0) {
        dbRef.entries[idx]!.best_score = best.score;
        dbRef.entries[idx]!.best_submission_id = best.id;
      } else {
        dbRef.entries.push({
          user_id: best.user_id,
          song_id: best.song_id,
          chart_id: best.chart_id,
          difficulty: best.difficulty,
          best_score: best.score,
          best_submission_id: best.id,
        });
      }

      // Durable audit row (the RPC inserts into moderation_actions).
      dbRef.moderationActions.push({
        actor_id: actorId,
        action: auditAction,
        target_type: "score_submission",
        target_id: submissionId,
        notes: notes ?? null,
      });
      return { exists: true };
    },
  };
}
