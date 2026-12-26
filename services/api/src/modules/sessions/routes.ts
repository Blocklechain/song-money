/**
 * Ranked gameplay SESSION endpoints (SPEC §16), mounted at `/sessions`.
 *
 *   POST /sessions       open a ranked session bound to song+difficulty+version
 *   GET  /sessions/:id    read one of the caller's sessions
 *
 * Auth is REQUIRED (ranked sessions are per authenticated user, SPEC §16). The
 * session id returned here is the join key for the one allowed score submission.
 */
import { Hono } from "hono";
import { z } from "zod";
import { RankedSessionStart } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { requireAuth, getAuth } from "../../auth-middleware.js";
import { validate, validateBody } from "../../validate.js";
import { startRankedSession, getSession } from "./service.js";
import { supabaseSessionStore } from "./store.js";
import { postgresRankedRateLimiter, rankedRateLimits } from "./rate-limit.js";

const routes = new Hono<AppEnv>();
const SessionIdParam = z.string().uuid("invalid session id");

/** POST /sessions — open a ranked session. */
routes.post("/", requireAuth, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, RankedSessionStart);
  // Live path uses the DURABLE, shared Postgres rate limiter (holds caps across
  // instances + restarts — rootLevelNeed #3). Unit tests inject their own.
  return c.json(
    await startRankedSession(auth.userId, body, supabaseSessionStore(), postgresRankedRateLimiter(), rankedRateLimits()),
    201,
  );
});

/** GET /sessions/:id — read the caller's session. */
routes.get("/:id", requireAuth, async (c) => {
  const auth = getAuth(c);
  const sessionId = validate(SessionIdParam, c.req.param("id"));
  return c.json(await getSession(auth.userId, sessionId));
});

export default routes;
