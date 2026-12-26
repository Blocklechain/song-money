/**
 * WORLD TOUR board endpoints (docs/design/world-tour-meta.md §5), mounted at
 * `/tour`. Every write is server-authoritative: the service computes rewards
 * from server-verified facts and the SECURITY DEFINER RPCs (0011) persist them
 * idempotently.
 *
 *   GET  /tour/cities           public catalog of city boards
 *   GET  /tour/sync             bootstrap + read the caller's energy + board (auth)
 *   POST /tour/move             spend an Encore and advance (auth)
 *   POST /tour/gig              resolve a verified gig's board reward (auth)
 *   POST /tour/chest/:id/open   open a chest (auth)
 *   POST /tour/milestone        claim a milestone chest (auth)
 *   POST /tour/travel           travel to the next city (auth)
 *   POST /tour/challenge        post a "beat my score" challenge from a gig (auth)
 *   GET  /tour/challenges       list open challenges (by song/city) (auth)
 *   POST /tour/challenge/:id/attempt  ghost-race a challenge (auth)
 *   GET  /tour/coop             list active co-op community events (auth)
 *   POST /tour/coop/:id/contribute    contribute a gig to a co-op meter (auth)
 */
import { Hono } from "hono";
import { z } from "zod";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, requireAuth } from "../../auth-middleware.js";
import { validate, validateBody } from "../../validate.js";
import { tourService } from "./service.js";

const routes = new Hono<AppEnv>();

const MoveBody = z.object({
  nonce: z.number().int().finite(),
  tapAccuracy: z.number().min(0).max(1).default(0),
});
const GigBody = z.object({ submissionId: z.string().uuid("invalid submission id") });
const MilestoneBody = z.object({ index: z.number().int().positive() });
const ChestIdParam = z.string().uuid("invalid chest id");
const ChallengeBody = z.object({
  submissionId: z.string().uuid("invalid submission id"),
  expiresInHours: z.number().int().min(0).max(720).optional(),
});
const ChallengesQuery = z.object({
  songId: z.string().uuid().optional(),
  cityId: z.string().min(1).max(64).optional(),
  limit: z.coerce.number().int().min(1).max(100).optional(),
});
const AttemptBody = z.object({ submissionId: z.string().uuid("invalid submission id") });
const ContributeBody = z.object({ submissionId: z.string().uuid("invalid submission id") });
const ChallengeIdParam = z.string().uuid("invalid challenge id");
const CoopIdParam = z.string().min(1).max(64);

/** GET /tour/cities — public city catalog (no auth). */
routes.get("/cities", async (c) => c.json({ cities: await tourService.cities() }));

/** GET /tour/sync — the caller's energy + board, bootstrapping on first touch. */
routes.get("/sync", requireAuth, async (c) => {
  const auth = getAuth(c);
  return c.json(await tourService.sync(auth.userId));
});

/** POST /tour/move — spend an Encore; the roll is computed server-side. */
routes.post("/move", requireAuth, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, MoveBody);
  return c.json(await tourService.move(auth.userId, body));
});

/** POST /tour/gig — resolve the board reward for a server-verified submission. */
routes.post("/gig", requireAuth, async (c) => {
  const auth = getAuth(c);
  const { submissionId } = await validateBody(c, GigBody);
  return c.json(await tourService.resolveGig(auth.userId, submissionId));
});

/** POST /tour/chest/:id/open — open a chest (server-seeded, disclosed odds). */
routes.post("/chest/:id/open", requireAuth, async (c) => {
  const auth = getAuth(c);
  const chestId = validate(ChestIdParam, c.req.param("id"));
  return c.json(await tourService.openChest(auth.userId, chestId));
});

/** POST /tour/milestone — claim the Nth milestone chest. */
routes.post("/milestone", requireAuth, async (c) => {
  const auth = getAuth(c);
  const { index } = await validateBody(c, MilestoneBody);
  return c.json(await tourService.claimMilestone(auth.userId, index));
});

/** POST /tour/travel — advance to the next city (headliner must be cleared). */
routes.post("/travel", requireAuth, async (c) => {
  const auth = getAuth(c);
  return c.json(await tourService.travel(auth.userId));
});

// --- async PvP-lite (v1) ---------------------------------------------------

/** POST /tour/challenge — post a "beat my score" challenge from a verified gig. */
routes.post("/challenge", requireAuth, async (c) => {
  const auth = getAuth(c);
  const { submissionId, expiresInHours } = await validateBody(c, ChallengeBody);
  return c.json(await tourService.postChallenge(auth.userId, submissionId, expiresInHours));
});

/** GET /tour/challenges — open challenges, optionally filtered by song or city. */
routes.get("/challenges", requireAuth, async (c) => {
  const q = validate(ChallengesQuery, c.req.query());
  return c.json({ challenges: await tourService.challenges(q) });
});

/** POST /tour/challenge/:id/attempt — ghost-race a challenge with your own gig. */
routes.post("/challenge/:id/attempt", requireAuth, async (c) => {
  const auth = getAuth(c);
  const challengeId = validate(ChallengeIdParam, c.req.param("id"));
  const { submissionId } = await validateBody(c, AttemptBody);
  return c.json(await tourService.recordAttempt(auth.userId, challengeId, submissionId));
});

/** GET /tour/coop — active co-op community events. */
routes.get("/coop", requireAuth, async (c) => {
  return c.json({ events: await tourService.coopEvents() });
});

/** POST /tour/coop/:id/contribute — add a gig's grade-weighted points to a meter. */
routes.post("/coop/:id/contribute", requireAuth, async (c) => {
  const auth = getAuth(c);
  const eventId = validate(CoopIdParam, c.req.param("id"));
  const { submissionId } = await validateBody(c, ContributeBody);
  return c.json(await tourService.contributeCoop(auth.userId, eventId, submissionId));
});

export default routes;
