/**
 * WORLD TOUR service (docs/design/world-tour-meta.md §3–§5). Orchestrates the
 * board loop: it computes every reward in TypeScript (reward.ts) from
 * SERVER-VERIFIED facts and calls the atomic/idempotent RPCs (store.ts). It
 * NEVER trusts a client-supplied grade, score, or energy value.
 *
 * Decisions (locked 2026-12-26): light-touch energy (moves cost 1 Encore,
 * catalog free-play is un-gated elsewhere); a gig grants Rep + bonus Encores and
 * sometimes a chest, but unlock tokens come ONLY from opening chests; gig XP is
 * granted separately by the progression hook.
 */
import { AppError } from "@songmoney/shared";
import {
  COOP_POINTS_BY_GRADE,
  DEFAULT_CHEST_ODDS,
  gigReward,
  hashSeed,
  mulberry32,
  nextPosition,
  rollChest,
  rollSteps,
  type ChestTier,
} from "./reward.js";
import { supabaseTourStore, type TourStore } from "./store.js";

/** One Encore per board move (light-touch energy). */
export const MOVE_COST = 1;

export interface MoveInput {
  /** Per-move nonce from the client (also the idempotency key); any integer. */
  nonce: number;
  /** On-beat tap accuracy in [0,1]; adds up to +2 steps. */
  tapAccuracy: number;
}

export function createTourService(store: TourStore = supabaseTourStore) {
  return {
    sync(userId: string) {
      return store.sync(userId);
    },

    cities() {
      return store.listCities();
    },

    /** Spend an Encore and advance; the roll outcome is computed server-side. */
    async move(userId: string, input: MoveInput) {
      const board = await store.getBoard(userId);
      if (!board) throw AppError.badRequest("No board — call /tour/sync first");
      const city = await store.getCity(board.city_id);
      if (!city) throw AppError.internal(`tour.move: city ${board.city_id} missing`);

      const tileCount = city.tiles.length;
      const steps = rollSteps(Number(board.rng_seed) >>> 0, input.nonce, input.tapAccuracy);
      const position = nextPosition(board.position, steps, tileCount);
      const tile = city.tiles[position] ?? { type: "unknown" };

      const res = await store.spendMove(userId, MOVE_COST, position, `move:${userId}:${input.nonce}`, {
        steps,
        tile: tile.type,
      });
      return { ...res, steps, position, tile };
    },

    /**
     * Resolve the board reward for a SERVER-VERIFIED gig (a submitted score).
     * The grade/difficulty come from score_submissions, never the client. XP is
     * NOT granted here (the progression hook owns it).
     */
    async resolveGig(userId: string, submissionId: string) {
      const gig = await store.getVerifiedGig(submissionId);
      if (!gig) throw AppError.notFound("No such score submission");
      if (gig.userId !== userId) throw AppError.forbidden("Submission belongs to another player");

      const board = await store.getBoard(userId);
      if (!board) throw AppError.badRequest("No board — call /tour/sync first");
      const city = await store.getCity(board.city_id);
      if (!city) throw AppError.internal(`tour.resolveGig: city ${board.city_id} missing`);

      const landed = city.tiles[board.position];
      const isHeadliner = landed?.type === "headliner";
      const reward = gigReward(gig.grade, gig.difficulty, isHeadliner);

      const res = await store.resolveGig({
        userId,
        idempotencyKey: `gig:${submissionId}`,
        submissionId,
        repDelta: reward.rep,
        encoreDelta: reward.encoreBonus,
        unlockTokens: 0, // tokens come only from chests (decision #2)
        chestTier: reward.chestTier,
        cityId: board.city_id,
        result: {
          grade: gig.grade,
          difficulty: gig.difficulty,
          is_headliner: isHeadliner,
          rep: reward.rep,
          encore_bonus: reward.encoreBonus,
          chest_tier: reward.chestTier,
        },
      });

      if (reward.clearsHeadliner && !res.duplicate) {
        await store.clearHeadliner(userId);
      }
      return { reward, ...res };
    },

    /** Open a chest; contents are rolled with a SERVER seed (disclosed odds). */
    async openChest(userId: string, chestId: string) {
      const chest = await store.getChest(userId, chestId);
      if (!chest) throw AppError.notFound("No such chest");

      const city = chest.city_id ? await store.getCity(chest.city_id) : null;
      const odds =
        city?.reward_table.chest_odds?.[chest.tier] ?? DEFAULT_CHEST_ODDS[chest.tier];
      const rolled = rollChest(odds, mulberry32(hashSeed(chestId)));

      const res = await store.openChest(userId, chestId, rolled.encores, rolled.unlockTokens, {
        tier: chest.tier,
        encores: rolled.encores,
        unlock_tokens: rolled.unlockTokens,
      });
      return { tier: chest.tier, reward: rolled, ...res };
    },

    /** Claim the Nth milestone chest once Rep crosses its threshold. */
    async claimMilestone(userId: string, index: number) {
      const board = await store.getBoard(userId);
      if (!board) throw AppError.badRequest("No board — call /tour/sync first");
      const city = await store.getCity(board.city_id);
      if (!city) throw AppError.internal(`tour.claimMilestone: city ${board.city_id} missing`);

      const ms = (city.reward_table.milestones ?? []).find((m) => m.index === index);
      if (!ms) throw AppError.notFound(`No milestone ${index} in ${board.city_id}`);

      const tier: ChestTier = ms.tier ?? "rare";
      return store.claimMilestone(
        userId,
        index,
        ms.rep,
        `ms:${userId}:${board.city_id}:${index}`,
        tier,
        board.city_id,
        { index, required_rep: ms.rep },
      );
    },

    /** Travel to the next city once the headliner is cleared. */
    async travel(userId: string) {
      const board = await store.getBoard(userId);
      if (!board) throw AppError.badRequest("No board — call /tour/sync first");
      if (!board.headliner_cleared) {
        throw AppError.badRequest("Beat the headliner before traveling");
      }

      const cities = await store.listCities();
      if (cities.length === 0) throw AppError.internal("tour.travel: no cities defined");
      const current = cities.find((c) => c.id === board.city_id);
      const currentTier = current?.tier ?? 0;
      // Next higher tier, else loop back to the lowest (endless tour).
      const next = cities.find((c) => c.tier > currentTier) ?? cities[0]!;

      const seed = hashSeed(`${userId}:${next.id}:${board.cities_cleared + 1}`);
      const res = await store.travel(userId, next.id, seed, `travel:${userId}:${board.cities_cleared}`);
      return { city: next.id, ...res };
    },

    // --- async PvP-lite (v1): challenges, ghost races, co-op -----------------

    /**
     * Post a "beat my score" challenge from one of the player's OWN verified
     * gigs. The score/grade/song/difficulty come from score_submissions — never
     * the client — so a challenge can't advertise a score the owner didn't earn.
     */
    async postChallenge(userId: string, submissionId: string, expiresInHours = 48) {
      const gig = await store.getVerifiedGig(submissionId);
      if (!gig) throw AppError.notFound("No such verified submission");
      if (gig.userId !== userId) throw AppError.forbidden("Not your submission");
      const board = await store.getBoard(userId);
      const expiresAt =
        expiresInHours > 0 ? new Date(Date.now() + expiresInHours * 3_600_000).toISOString() : null;
      const id = await store.postChallenge({
        ownerId: userId,
        songId: gig.songId,
        difficulty: gig.difficulty,
        cityId: board?.city_id ?? null,
        score: gig.score,
        grade: gig.grade,
        submissionId,
        expiresAt,
      });
      return { id, score: gig.score, grade: gig.grade, song_id: gig.songId };
    },

    challenges(filter: { songId?: string; cityId?: string; limit?: number }) {
      const limit = Math.min(Math.max(filter.limit ?? 25, 1), 100);
      return store.listChallenges({ songId: filter.songId, cityId: filter.cityId, limit });
    },

    /**
     * Record a ghost-race attempt against a challenge using the player's OWN
     * verified submission. Win/loss is decided server-side (the RPC compares to
     * the owner's target); the response says whether you beat it.
     */
    async recordAttempt(userId: string, challengeId: string, submissionId: string) {
      const challenge = await store.getChallenge(challengeId);
      if (!challenge) throw AppError.notFound("No such challenge");
      if (challenge.expires_at && Date.parse(challenge.expires_at) <= Date.now()) {
        throw AppError.badRequest("Challenge has expired");
      }
      const gig = await store.getVerifiedGig(submissionId);
      if (!gig) throw AppError.notFound("No such verified submission");
      if (gig.userId !== userId) throw AppError.forbidden("Not your submission");
      if (gig.songId !== challenge.song_id) {
        throw AppError.badRequest("Attempt must be on the challenge's song");
      }
      return store.recordAttempt(challengeId, userId, gig.score, gig.grade, submissionId);
    },

    coopEvents() {
      return store.listCoop();
    },

    /**
     * Contribute to a co-op community meter from a verified gig. The amount is
     * SERVER-decided from the gig's grade (COOP_POINTS_BY_GRADE), so the shared
     * meter cannot be inflated by a client-supplied number.
     */
    async contributeCoop(userId: string, eventId: string, submissionId: string) {
      const gig = await store.getVerifiedGig(submissionId);
      if (!gig) throw AppError.notFound("No such verified submission");
      if (gig.userId !== userId) throw AppError.forbidden("Not your submission");
      const amount = COOP_POINTS_BY_GRADE[gig.grade] ?? 1;
      return store.contributeCoop(eventId, userId, amount);
    },
  };
}

/** Default instance bound to the Supabase store (used by routes). */
export const tourService = createTourService();
