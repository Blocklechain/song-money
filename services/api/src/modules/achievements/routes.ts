/**
 * ACHIEVEMENTS endpoints (SPEC §9), mounted at `/achievements`.
 *
 *   GET /achievements            catalog + (with auth) the caller's progress
 *
 * Optional auth: anonymous callers get the public catalog with everything
 * locked; an authenticated caller gets unlock state + progress bars. Unlocks are
 * granted only by the progression award hook — there is no write endpoint.
 */
import { Hono } from "hono";
import type { AppEnv } from "../../auth-middleware.js";
import { optionalAuth } from "../../auth-middleware.js";
import { listAchievements } from "./service.js";

const routes = new Hono<AppEnv>();

/** GET /achievements — catalog + per-player progress when authenticated. */
routes.get("/", optionalAuth, async (c) => {
  const auth = c.get("auth");
  return c.json(await listAchievements(auth?.userId ?? null));
});

export default routes;
