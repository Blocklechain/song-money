/**
 * PROGRESSION read endpoints (SPEC §9), mounted at `/progression`.
 *
 *   GET /progression/me          the caller's own progression (auth)
 *   GET /progression/user/:id    a player's public progression by user id
 *
 * Progression is public (SPEC §2C public profiles), so the by-id read needs no
 * auth. There is NO write endpoint by design — all state is granted server-side
 * by the award hook fired from the scores subsystem (SPEC §9/§16). The public
 * profile keyed by handle is served by the leaderboards module (`PlayerProfile`).
 */
import { Hono } from "hono";
import { z } from "zod";
import type { AppEnv } from "../../auth-middleware.js";
import { requireAuth, getAuth } from "../../auth-middleware.js";
import { validate } from "../../validate.js";
import { getProgression } from "./service.js";

const routes = new Hono<AppEnv>();
const UserIdParam = z.string().uuid("invalid user id");

/** GET /progression/me — the authenticated player's progression. */
routes.get("/me", requireAuth, async (c) => {
  const auth = getAuth(c);
  return c.json(await getProgression(auth.userId));
});

/** GET /progression/user/:id — a player's public progression by user id. */
routes.get("/user/:id", async (c) => {
  const userId = validate(UserIdParam, c.req.param("id"));
  return c.json(await getProgression(userId));
});

export default routes;
