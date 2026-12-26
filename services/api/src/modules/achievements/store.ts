/**
 * Achievements data access (SPEC §9, §17) behind the `AchievementStore` seam.
 * Read-only: the catalog is code-owned (`catalog.ts`), unlock WRITES happen only
 * inside the atomic `award_progression` RPC (progression module). This store
 * reads the caller's unlock set + progression snapshot to render progress bars.
 */
import { AppError } from "@songmoney/shared";
import type { ProgressionState } from "@songmoney/contracts";
import { db } from "../../db.js";

/** A player's achievement/progress read model. */
export interface AchievementPlayerRow {
  /** code → unlocked_at ISO. */
  unlocked: Map<string, string>;
  /** Progression snapshot (null → a fresh level-1 player with zeroed totals). */
  state: ProgressionState | null;
}

export interface AchievementStore {
  loadPlayer(userId: string): Promise<AchievementPlayerRow>;
}

export function supabaseAchievementStore(): AchievementStore {
  return {
    async loadPlayer(userId) {
      const { data: rows, error } = await db()
        .from("player_achievements")
        .select("unlocked_at, achievements!inner(code)")
        .eq("user_id", userId);
      if (error) throw AppError.internal(`achievements: unlock read failed: ${error.message}`);
      const unlocked = new Map<string, string>();
      for (const r of rows ?? []) {
        const a = (r as { achievements?: { code?: string } | { code?: string }[] }).achievements;
        const first = Array.isArray(a) ? a[0] : a;
        if (first?.code) unlocked.set(first.code, (r as { unlocked_at?: string }).unlocked_at ?? "");
      }

      const { data: prog } = await db()
        .from("player_progression")
        .select("xp, level, rank_tier, stars, updated_at")
        .eq("user_id", userId)
        .maybeSingle();
      const { data: totalsRow } = await db()
        .from("player_progression_totals")
        .select(
          "songs_played, distinct_songs, distinct_artists, ranked_submissions, full_combos, perfect_plays, s_grades, best_combo",
        )
        .eq("user_id", userId)
        .maybeSingle();

      const state: ProgressionState | null = prog
        ? {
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
          }
        : null;

      return { unlocked, state };
    },
  };
}
