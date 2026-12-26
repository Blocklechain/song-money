/**
 * SCORE submission + shareable-result endpoints (SPEC §16, §21 Phase 4),
 * mounted at `/scores`.
 *
 *   POST /scores                    submit a session's result (authoritative recompute)
 *   GET  /scores/:id/share          public shareable result card (accepted only)
 *
 * Submission requires auth (per-user ranked results). The share read is public
 * (read-only leaderboard website, SPEC §2C); flagged/removed results 404.
 */
import { Hono } from "hono";
import { z } from "zod";
import { ScoreSubmission } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { requireAuth, getAuth } from "../../auth-middleware.js";
import { validate, validateBody } from "../../validate.js";
import { submitScore, getShareableResult } from "./service.js";
import { supabaseScoreStore } from "./store.js";
import { postgresRankedRateLimiter, rankedRateLimits } from "../sessions/rate-limit.js";

const routes = new Hono<AppEnv>();
const SubmissionIdParam = z.string().uuid("invalid submission id");

/** POST /scores — submit the one allowed result for a ranked session. */
routes.post("/", requireAuth, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, ScoreSubmission);
  // Durable, shared submission rate limit (rootLevelNeed #3). Unit tests inject
  // their own limiter; the live path uses the Postgres-backed one.
  return c.json(
    await submitScore(auth.userId, body, supabaseScoreStore(), postgresRankedRateLimiter(), rankedRateLimits()),
    201,
  );
});

/** GET /scores/:id/share — public shareable result (accepted submissions only). */
routes.get("/:id/share", async (c) => {
  const submissionId = validate(SubmissionIdParam, c.req.param("id"));
  return c.json(await getShareableResult(submissionId));
});

export default routes;
