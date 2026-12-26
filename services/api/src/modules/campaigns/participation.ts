/**
 * CAMPAIGN-GOAL participation hook (SPEC §11). The campaign-side analogue of the
 * Phase-5 progression award hook: the scores accepted-submission path calls
 * `advanceCampaignGoalsForSubmission` once per ACCEPTED ranked submission. For
 * each ACTIVE campaign (effective status derived from the server clock) whose
 * tracklist contains the played song, it evaluates that campaign's goals with the
 * PURE rules (goal-rules.ts), upserts `campaign_participation` server-
 * authoritatively (idempotent per (campaign,user,goal) — progress is recomputed
 * from derived state, never incremented), and emits the `campaign_participation`
 * analytics event (PHASE6 §4).
 *
 * SERVER IS THE SOLE AUTHORITY: nothing here trusts a client total; goals are
 * cosmetic/noncompetitive (no pay-to-win). Never throws — a campaign-subsystem
 * failure can never roll back or fail the already-committed score.
 */
import type {
  AnalyticsEventInput,
  CampaignGoal,
  Difficulty,
  ProgressionAwardEvent,
} from "@songmoney/contracts";
import { AppError } from "@songmoney/shared";
import { db } from "../../db.js";
import { logger } from "../../logger.js";
import { emitAnalyticsEvent } from "../analytics/emit.js";
import { effectiveStatus } from "./rules.js";
import { evaluateCampaignGoal, type GoalFacts } from "./goal-rules.js";

/** A campaign (with its owner + window) that lists the played song. */
export interface CandidateCampaign {
  campaign_id: string;
  artist_id: string;
  status: string;
  starts_at: string | null;
  ends_at: string | null;
}

/** One upserted participation outcome (for the hook's summary / tests). */
export interface ParticipationUpsert {
  campaign_id: string;
  goal_id: string;
  completed: boolean;
}

/** The hook's summary result. */
export interface CampaignParticipationResult {
  campaigns_evaluated: number;
  upserts: ParticipationUpsert[];
}

/** Data port for the participation hook (tests inject an in-memory fake). */
export interface CampaignGoalStore {
  /** Campaigns (any published lifecycle) whose tracklist contains `songId`. */
  candidateCampaignsForSong(songId: string): Promise<CandidateCampaign[]>;
  /** The goals attached to a campaign. */
  goalsForCampaign(campaignId: string): Promise<CampaignGoal[]>;
  /** The campaign's full tracklist (song ids). */
  songIdsForCampaign(campaignId: string): Promise<string[]>;
  /** Distinct difficulties the user has ACCEPTED plays of for a song. */
  acceptedDifficultiesForSong(userId: string, songId: string): Promise<Difficulty[]>;
  /** Distinct song ids (among `songIds`) the user has an ACCEPTED play of. */
  acceptedSongIdsInCampaign(userId: string, songIds: string[]): Promise<string[]>;
  /** Idempotent upsert of a participation row; keeps an earlier completion. */
  upsertParticipation(input: {
    campaign_id: string;
    user_id: string;
    goal_id: string;
    progress: Record<string, unknown>;
    completed: boolean;
    now: Date;
  }): Promise<void>;
}

/** The injectable hook signature the scores accepted-path uses. */
export type CampaignGoalHook = (
  event: ProgressionAwardEvent,
  now?: Date,
  store?: CampaignGoalStore,
  emit?: (input: AnalyticsEventInput, actingUserId: string | null) => Promise<boolean>,
) => Promise<CampaignParticipationResult>;

/**
 * Advance campaign goals for one accepted submission (SPEC §11, PHASE6 §4).
 * Never throws: on any failure it logs and returns what it managed, so the
 * committed score is never affected.
 */
export async function advanceCampaignGoalsForSubmission(
  event: ProgressionAwardEvent,
  now: Date = new Date(),
  store: CampaignGoalStore = supabaseCampaignGoalStore(),
  emit: (input: AnalyticsEventInput, actingUserId: string | null) => Promise<boolean> = emitAnalyticsEvent,
): Promise<CampaignParticipationResult> {
  const result: CampaignParticipationResult = { campaigns_evaluated: 0, upserts: [] };
  try {
    const candidates = await store.candidateCampaignsForSong(event.song_id);
    for (const c of candidates) {
      // Only EFFECTIVELY-active campaigns advance goals (server clock — SPEC §11).
      const eff = effectiveStatus({ status: c.status, starts_at: c.starts_at, ends_at: c.ends_at }, now);
      if (eff !== "active") continue;

      const goals = await store.goalsForCampaign(c.campaign_id);
      if (goals.length === 0) continue;
      result.campaigns_evaluated += 1;

      const needsSong = goals.some((g) => g.kind === "complete_all");
      const needsTracklist = goals.some((g) => g.kind === "complete_every_track");
      const [campaignSongIds, difficultiesForSong] = await Promise.all([
        needsTracklist ? store.songIdsForCampaign(c.campaign_id) : Promise.resolve<string[]>([]),
        needsSong
          ? store.acceptedDifficultiesForSong(event.user_id, event.song_id)
          : Promise.resolve<Difficulty[]>([]),
      ]);
      const completedSongsInCampaign = needsTracklist
        ? await store.acceptedSongIdsInCampaign(event.user_id, campaignSongIds)
        : [];
      const facts: GoalFacts = { difficultiesForSong, completedSongsInCampaign, campaignSongIds };

      let touchedThisCampaign = false;
      for (const goal of goals) {
        const outcome = evaluateCampaignGoal(goal, event, facts);
        if (!outcome) continue;
        await store.upsertParticipation({
          campaign_id: c.campaign_id,
          user_id: event.user_id,
          goal_id: outcome.goal_id,
          progress: outcome.progress,
          completed: outcome.completed,
          now,
        });
        result.upserts.push({ campaign_id: c.campaign_id, goal_id: outcome.goal_id, completed: outcome.completed });
        touchedThisCampaign = true;
      }

      if (touchedThisCampaign) {
        // Analytics producer (PHASE6 §4): one campaign_participation per campaign
        // the player advanced in. Fire-and-forget; never throws.
        await emit(
          {
            kind: "campaign_participation",
            campaign_id: c.campaign_id,
            artist_id: c.artist_id,
            song_id: event.song_id,
            props: {},
          },
          event.user_id,
        );
      }
    }
  } catch (err) {
    logger().warn("campaigns.participation hook failed (swallowed)", {
      submissionId: event.submission_id,
      error: err instanceof Error ? err.message : String(err),
    });
  }
  return result;
}

/** Supabase-backed goal store used at runtime (service-role; asserts in code). */
export function supabaseCampaignGoalStore(): CampaignGoalStore {
  return {
    async candidateCampaignsForSong(songId) {
      const { data: links, error: linkErr } = await db()
        .from("campaign_songs")
        .select("campaign_id")
        .eq("song_id", songId);
      if (linkErr) throw AppError.internal(`participation: tracklist read failed: ${linkErr.message}`);
      const ids = [...new Set((links ?? []).map((r) => r.campaign_id as string))];
      if (ids.length === 0) return [];
      const { data: camps, error: campErr } = await db()
        .from("campaigns")
        .select("id, artist_id, status, starts_at, ends_at")
        .in("id", ids)
        .in("status", ["active", "scheduled", "expired"]);
      if (campErr) throw AppError.internal(`participation: campaigns read failed: ${campErr.message}`);
      return (camps ?? []).map((c) => ({
        campaign_id: c.id as string,
        artist_id: c.artist_id as string,
        status: c.status as string,
        starts_at: (c.starts_at as string | null) ?? null,
        ends_at: (c.ends_at as string | null) ?? null,
      }));
    },

    async goalsForCampaign(campaignId) {
      const { data, error } = await db()
        .from("campaign_goals")
        .select("id, campaign_id, kind, params, reward_badge")
        .eq("campaign_id", campaignId);
      if (error) throw AppError.internal(`participation: goals read failed: ${error.message}`);
      return (data ?? []).map((r) => ({
        id: r.id as string,
        campaign_id: r.campaign_id as string,
        kind: r.kind as CampaignGoal["kind"],
        params: (r.params as Record<string, unknown>) ?? {},
        reward_badge: (r.reward_badge as string | null) ?? null,
      }));
    },

    async songIdsForCampaign(campaignId) {
      const { data, error } = await db()
        .from("campaign_songs")
        .select("song_id, position")
        .eq("campaign_id", campaignId)
        .order("position", { ascending: true });
      if (error) throw AppError.internal(`participation: tracklist read failed: ${error.message}`);
      return (data ?? []).map((r) => r.song_id as string);
    },

    async acceptedDifficultiesForSong(userId, songId) {
      const { data, error } = await db()
        .from("score_submissions")
        .select("song_charts!inner(difficulty)")
        .eq("user_id", userId)
        .eq("song_id", songId)
        .eq("flagged", false);
      if (error) throw AppError.internal(`participation: difficulties read failed: ${error.message}`);
      const out = new Set<Difficulty>();
      for (const r of data ?? []) {
        const chart = Array.isArray(r.song_charts) ? r.song_charts[0] : r.song_charts;
        const d = (chart as { difficulty?: Difficulty } | null)?.difficulty;
        if (d) out.add(d);
      }
      return [...out];
    },

    async acceptedSongIdsInCampaign(userId, songIds) {
      if (songIds.length === 0) return [];
      const { data, error } = await db()
        .from("score_submissions")
        .select("song_id")
        .eq("user_id", userId)
        .eq("flagged", false)
        .in("song_id", songIds);
      if (error) throw AppError.internal(`participation: campaign plays read failed: ${error.message}`);
      return [...new Set((data ?? []).map((r) => r.song_id as string))];
    },

    async upsertParticipation(input) {
      // Idempotent per (campaign, user, goal): recompute the snapshot and keep an
      // earlier completion timestamp if the row is already completed.
      const { data: existing, error: readErr } = await db()
        .from("campaign_participation")
        .select("id, completed_at")
        .eq("campaign_id", input.campaign_id)
        .eq("user_id", input.user_id)
        .eq("goal_id", input.goal_id)
        .maybeSingle();
      if (readErr) throw AppError.internal(`participation: read failed: ${readErr.message}`);
      const priorCompletedAt = (existing as { completed_at?: string | null } | null)?.completed_at ?? null;
      const completed_at = priorCompletedAt ?? (input.completed ? input.now.toISOString() : null);
      const { error } = await db()
        .from("campaign_participation")
        .upsert(
          {
            campaign_id: input.campaign_id,
            user_id: input.user_id,
            goal_id: input.goal_id,
            progress: input.progress,
            completed_at,
          },
          { onConflict: "campaign_id,user_id,goal_id" },
        );
      if (error) throw AppError.internal(`participation: upsert failed: ${error.message}`);
    },
  };
}
