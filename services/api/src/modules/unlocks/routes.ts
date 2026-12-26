/**
 * Unlock endpoints (SPEC §10), mounted at `/unlocks`.
 *
 *   POST /unlocks   spend one unlock token to unlock a published song forever
 *                   (idempotent — a replay returns already_unlocked, no charge).
 */
import { Hono } from "hono";
import { UnlockRequest } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, requireAuth } from "../../auth-middleware.js";
import { validateBody } from "../../validate.js";
import { unlockSong } from "./service.js";
import { rateLimitMiddleware, abuseRateLimits, userKey } from "../sessions/rate-limit.js";

const routes = new Hono<AppEnv>();

// Abuse coverage (SPEC §19): token spend, keyed by user id (after requireAuth).
const unlockLimit = rateLimitMiddleware({
  surface: "unlocks",
  rule: abuseRateLimits().unlocks,
  key: userKey,
});

routes.post("/", requireAuth, unlockLimit, async (c) => {
  const { userId } = getAuth(c);
  const body = await validateBody(c, UnlockRequest);
  const result = await unlockSong(userId, body.song_id);
  return c.json(result, result.already_unlocked ? 200 : 201);
});

export default routes;
