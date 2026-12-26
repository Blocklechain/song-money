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

export default routes;
