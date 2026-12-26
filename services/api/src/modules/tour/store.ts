/**
 * WORLD TOUR data access (docs/design/world-tour-meta.md §4, §5). All DB IO sits
 * behind the `TourStore` seam so the service is unit-testable against a fake.
 *
 * Every value-moving write is a SECURITY DEFINER RPC owned by this module's
 * migration (supabase/migrations/0011_world_tour.sql): the service computes the
 * math in TypeScript (reward.ts) and these calls only persist precomputed deltas
 * atomically + dedupe by an idempotency key — same stance as economy (0006) and
 * progression (0008). Gig XP is granted elsewhere (award_progression); the tour
 * RPCs never touch XP.
 */
import { AppError } from "@songmoney/shared";
import { db } from "../../db.js";
import type { ChestTier, Difficulty, Grade } from "./reward.js";

function isMissingFunction(error: { code?: string; message?: string }): boolean {
  if (error?.code === "PGRST202") return true;
  const msg = (error?.message ?? "").toLowerCase();
  return msg.includes("could not find the function") || msg.includes("does not exist");
}

const MIGRATION_HINT =
  "the World Tour RPCs (migration 0011_world_tour.sql) have not been applied";

// --- Shapes mirrored from 0011 ---------------------------------------------

export interface EnergySnapshot {
  encores: number;
  cap: number;
  regen_seconds: number;
  next_at: string | null;
  full_at: string | null;
  updated_at?: string;
}

export interface BoardSnapshot {
  city_id: string;
  position: number;
  rep: number;
  milestones_claimed: number;
  headliner_cleared: boolean;
  cities_cleared: number;
  rng_seed: number;
  updated_at: string;
}

export interface ChestRef {
  id: string;
  city_id: string | null;
  tier: ChestTier;
  source: string;
  created_at: string;
}

export interface TourSyncResult {
  energy: EnergySnapshot;
  board: BoardSnapshot | null;
  chests: ChestRef[];
}

export interface Tile {
  type: string;
  [key: string]: unknown;
}

export interface MilestoneDef {
  index: number;
  rep: number;
  tier: ChestTier;
}

export interface CityTemplate {
  id: string;
  name: string;
  tier: number;
  min_level: number;
  theme: Record<string, unknown>;
  tiles: Tile[];
  milestone_target: number;
  reward_table: {
    milestones?: MilestoneDef[];
    chest_odds?: Partial<Record<ChestTier, { encores: number[]; unlock_token_pct: number }>>;
    [k: string]: unknown;
  };
}

export interface VerifiedGig {
  userId: string;
  songId: string;
  chartId: string;
  grade: Grade;
  score: number;
  difficulty: Difficulty;
}

/** Params the service hands the gig-resolution RPC (all deltas precomputed). */
export interface ResolveGigParams {
  userId: string;
  idempotencyKey: string;
  submissionId: string;
  repDelta: number;
  encoreDelta: number;
  unlockTokens: number;
  chestTier: ChestTier | null;
  cityId: string;
  result: Record<string, unknown>;
}

export interface TourStore {
  sync(userId: string): Promise<TourSyncResult>;
  listCities(): Promise<CityTemplate[]>;
  getCity(cityId: string): Promise<CityTemplate | null>;
  getBoard(userId: string): Promise<BoardSnapshot | null>;
  getVerifiedGig(submissionId: string): Promise<VerifiedGig | null>;
  getChest(userId: string, chestId: string): Promise<ChestRef | null>;
  spendMove(
    userId: string,
    cost: number,
    newPosition: number,
    idempotencyKey: string,
    result: Record<string, unknown>,
  ): Promise<{ duplicate: boolean; energy: Record<string, unknown>; position?: number }>;
  resolveGig(p: ResolveGigParams): Promise<Record<string, unknown>>;
  clearHeadliner(userId: string): Promise<void>;
  openChest(
    userId: string,
    chestId: string,
    encoreDelta: number,
    unlockTokens: number,
    result: Record<string, unknown>,
  ): Promise<Record<string, unknown>>;
  claimMilestone(
    userId: string,
    index: number,
    requiredRep: number,
    idempotencyKey: string,
    tier: ChestTier,
    cityId: string,
    result: Record<string, unknown>,
  ): Promise<Record<string, unknown>>;
  travel(
    userId: string,
    nextCityId: string,
    rngSeed: number,
    idempotencyKey: string,
  ): Promise<Record<string, unknown>>;
  // --- async PvP-lite (v1) -------------------------------------------------
  postChallenge(p: PostChallengeParams): Promise<string>;
  listChallenges(filter: ChallengeFilter): Promise<ChallengeRow[]>;
  getChallenge(id: string): Promise<ChallengeRow | null>;
  recordAttempt(
    challengeId: string,
    userId: string,
    score: number,
    grade: Grade,
    submissionId: string,
  ): Promise<AttemptResult>;
  listCoop(): Promise<CoopEventRow[]>;
  contributeCoop(eventId: string, userId: string, amount: number): Promise<CoopResult>;
}

// --- async PvP-lite shapes (mirrored from 0011) ----------------------------

export interface PostChallengeParams {
  ownerId: string;
  songId: string;
  difficulty: Difficulty;
  cityId: string | null;
  score: number;
  grade: Grade;
  submissionId: string;
  expiresAt: string | null;
}

export interface ChallengeFilter {
  songId?: string;
  cityId?: string;
  limit: number;
}

export interface ChallengeRow {
  id: string;
  owner_id: string;
  song_id: string;
  difficulty: Difficulty;
  city_id: string | null;
  score: number;
  grade: Grade;
  submission_id: string | null;
  created_at: string;
  expires_at: string | null;
}

export interface AttemptResult {
  won: boolean;
  target: number;
  score: number;
}

export interface CoopEventRow {
  id: string;
  name: string;
  target: number;
  progress: number;
  reward: Record<string, unknown>;
  starts_at: string;
  ends_at: string | null;
  active: boolean;
}

export interface CoopResult {
  progress: number;
  target: number;
  complete: boolean;
}

function fail(context: string, error: { code?: string; message?: string }): never {
  if (isMissingFunction(error)) throw AppError.internal(`tour.${context}: ${MIGRATION_HINT}`);
  throw AppError.internal(`tour.${context}: ${error.message ?? "db error"}`);
}

export const supabaseTourStore: TourStore = {
  async sync(userId) {
    const { data, error } = await db().rpc("tour_sync", { p_user_id: userId });
    if (error) fail("sync", error);
    return (data ?? { energy: {}, board: null, chests: [] }) as TourSyncResult;
  },

  async listCities() {
    const { data, error } = await db()
      .from("tour_board_templates")
      .select("id, name, tier, min_level, theme, tiles, milestone_target, reward_table")
      .eq("active", true)
      .order("tier", { ascending: true });
    if (error) throw AppError.internal(`tour.listCities: ${error.message}`);
    return (data ?? []) as unknown as CityTemplate[];
  },

  async getCity(cityId) {
    const { data, error } = await db()
      .from("tour_board_templates")
      .select("id, name, tier, min_level, theme, tiles, milestone_target, reward_table")
      .eq("id", cityId)
      .maybeSingle();
    if (error) throw AppError.internal(`tour.getCity: ${error.message}`);
    return (data ?? null) as unknown as CityTemplate | null;
  },

  async getBoard(userId) {
    const { data, error } = await db()
      .from("tour_board_state")
      .select(
        "city_id, position, rep, milestones_claimed, headliner_cleared, cities_cleared, rng_seed, updated_at",
      )
      .eq("user_id", userId)
      .maybeSingle();
    if (error) throw AppError.internal(`tour.getBoard: ${error.message}`);
    return (data ?? null) as unknown as BoardSnapshot | null;
  },

  async getVerifiedGig(submissionId) {
    const { data, error } = await db()
      .from("score_submissions")
      .select("user_id, song_id, chart_id, grade, score")
      .eq("id", submissionId)
      .maybeSingle();
    if (error) throw AppError.internal(`tour.getVerifiedGig: ${error.message}`);
    if (!data) return null;
    const row = data as {
      user_id: string;
      song_id: string;
      chart_id: string;
      grade: Grade;
      score: number;
    };
    const { data: chart, error: cErr } = await db()
      .from("song_charts")
      .select("difficulty")
      .eq("id", row.chart_id)
      .maybeSingle();
    if (cErr) throw AppError.internal(`tour.getVerifiedGig(chart): ${cErr.message}`);
    return {
      userId: row.user_id,
      songId: row.song_id,
      chartId: row.chart_id,
      grade: row.grade,
      score: row.score,
      difficulty: ((chart as { difficulty?: Difficulty } | null)?.difficulty ?? "medium"),
    };
  },

  async getChest(userId, chestId) {
    const { data, error } = await db()
      .from("tour_chests")
      .select("id, city_id, tier, source, created_at, opened")
      .eq("id", chestId)
      .eq("user_id", userId)
      .maybeSingle();
    if (error) throw AppError.internal(`tour.getChest: ${error.message}`);
    return (data ?? null) as unknown as ChestRef | null;
  },

  async spendMove(userId, cost, newPosition, idempotencyKey, result) {
    const { data, error } = await db().rpc("tour_spend_energy_and_move", {
      p_user_id: userId,
      p_cost: cost,
      p_new_position: newPosition,
      p_idempotency_key: idempotencyKey,
      p_result: result,
    });
    if (error) fail("spendMove", error);
    return data as { duplicate: boolean; energy: Record<string, unknown>; position?: number };
  },

  async resolveGig(p) {
    const { data, error } = await db().rpc("tour_resolve_gig", {
      p_user_id: p.userId,
      p_idempotency_key: p.idempotencyKey,
      p_submission_id: p.submissionId,
      p_rep_delta: p.repDelta,
      p_encore_delta: p.encoreDelta,
      p_unlock_tokens: p.unlockTokens,
      p_chest_tier: p.chestTier,
      p_city_id: p.cityId,
      p_result: p.result,
    });
    if (error) fail("resolveGig", error);
    return (data ?? {}) as Record<string, unknown>;
  },

  async clearHeadliner(userId) {
    const { error } = await db().rpc("tour_clear_headliner", { p_user_id: userId });
    if (error) fail("clearHeadliner", error);
  },

  async openChest(userId, chestId, encoreDelta, unlockTokens, result) {
    const { data, error } = await db().rpc("tour_open_chest", {
      p_user_id: userId,
      p_chest_id: chestId,
      p_encore_delta: encoreDelta,
      p_unlock_tokens: unlockTokens,
      p_result: result,
    });
    if (error) fail("openChest", error);
    return (data ?? {}) as Record<string, unknown>;
  },

  async claimMilestone(userId, index, requiredRep, idempotencyKey, tier, cityId, result) {
    const { data, error } = await db().rpc("tour_claim_milestone", {
      p_user_id: userId,
      p_milestone_index: index,
      p_required_rep: requiredRep,
      p_idempotency_key: idempotencyKey,
      p_chest_tier: tier,
      p_city_id: cityId,
      p_result: result,
    });
    if (error) fail("claimMilestone", error);
    return (data ?? {}) as Record<string, unknown>;
  },

  async travel(userId, nextCityId, rngSeed, idempotencyKey) {
    const { data, error } = await db().rpc("tour_travel_city", {
      p_user_id: userId,
      p_next_city_id: nextCityId,
      p_rng_seed: rngSeed,
      p_idempotency_key: idempotencyKey,
    });
    if (error) fail("travel", error);
    return (data ?? {}) as Record<string, unknown>;
  },

  async postChallenge(p) {
    const { data, error } = await db().rpc("tour_post_challenge", {
      p_owner_id: p.ownerId,
      p_song_id: p.songId,
      p_difficulty: p.difficulty,
      p_city_id: p.cityId,
      p_score: p.score,
      p_grade: p.grade,
      p_submission_id: p.submissionId,
      p_expires_at: p.expiresAt,
    });
    if (error) fail("postChallenge", error);
    return String(data);
  },

  async listChallenges(filter) {
    let q = db()
      .from("tour_challenges")
      .select("id, owner_id, song_id, difficulty, city_id, score, grade, submission_id, created_at, expires_at")
      .order("created_at", { ascending: false })
      .limit(filter.limit);
    if (filter.songId) q = q.eq("song_id", filter.songId);
    if (filter.cityId) q = q.eq("city_id", filter.cityId);
    const { data, error } = await q;
    if (error) throw AppError.internal(`tour.listChallenges: ${error.message}`);
    const now = Date.now();
    // Hide expired challenges (defence-in-depth; the UI also filters).
    return ((data ?? []) as unknown as ChallengeRow[]).filter(
      (r) => !r.expires_at || Date.parse(r.expires_at) > now,
    );
  },

  async getChallenge(id) {
    const { data, error } = await db()
      .from("tour_challenges")
      .select("id, owner_id, song_id, difficulty, city_id, score, grade, submission_id, created_at, expires_at")
      .eq("id", id)
      .maybeSingle();
    if (error) throw AppError.internal(`tour.getChallenge: ${error.message}`);
    return (data ?? null) as unknown as ChallengeRow | null;
  },

  async recordAttempt(challengeId, userId, score, grade, submissionId) {
    const { data, error } = await db().rpc("tour_record_attempt", {
      p_challenge_id: challengeId,
      p_user_id: userId,
      p_score: score,
      p_grade: grade,
      p_submission_id: submissionId,
    });
    if (error) fail("recordAttempt", error);
    return data as AttemptResult;
  },

  async listCoop() {
    const { data, error } = await db()
      .from("tour_coop_events")
      .select("id, name, target, progress, reward, starts_at, ends_at, active")
      .eq("active", true)
      .order("starts_at", { ascending: false });
    if (error) throw AppError.internal(`tour.listCoop: ${error.message}`);
    const now = Date.now();
    return ((data ?? []) as unknown as CoopEventRow[]).filter(
      (e) => !e.ends_at || Date.parse(e.ends_at) > now,
    );
  },

  async contributeCoop(eventId, userId, amount) {
    const { data, error } = await db().rpc("tour_contribute_coop", {
      p_event_id: eventId,
      p_user_id: userId,
      p_amount: amount,
    });
    if (error) fail("contributeCoop", error);
    return data as CoopResult;
  },
};
