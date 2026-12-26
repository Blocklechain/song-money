/**
 * CHALLENGES endpoints (SPEC §9 retention), mounted at `/challenges`.
 *
 *   GET /challenges              the current daily + weekly challenge(s)
 *
 * Optional auth: anonymous callers see the challenges with zeroed progress; an
 * authenticated caller gets their own progress overlaid. Challenges rotate on
 * SERVER time (deterministic) and advance only via the progression award hook —
 * there is no write endpoint.
 */
import { Hono } from "hono";
import type { AppEnv } from "../../auth-middleware.js";
import { optionalAuth } from "../../auth-middleware.js";
import { getChallenges } from "./service.js";

const routes = new Hono<AppEnv>();

/** GET /challenges — current daily + weekly challenges (progress when authed). */
routes.get("/", optionalAuth, async (c) => {
  const auth = c.get("auth");
  return c.json(await getChallenges(auth?.userId ?? null));
});

export default routes;
