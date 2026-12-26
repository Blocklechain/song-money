/**
 * Reports module — Phase-7 user-facing content-reporting surface (SPEC §15).
 * Mounted at `/reports` by the folder auto-loader (src/router.ts).
 *
 *   POST /reports        file a content report (song/campaign/artist/USER)
 *   GET  /reports/mine   the caller's own reports
 *
 * This is the Phase-7 reporting surface that adds `user` targets on top of the
 * Phase-1 `/moderation/reports` endpoint. Whether the two are ultimately merged
 * is a lead integration decision — see README rootLevelNeeds. Every route
 * requires an authenticated principal (§14). ADMIN review of these reports lives
 * in the `admin` module (not here) — a reporter can only file, never decide
 * (authority boundary, SPEC §14/§15).
 */
import { Hono } from "hono";
import { CreateReportInput } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { requireAuth, getAuth } from "../../auth-middleware.js";
import { validateBody } from "../../validate.js";
import { supabaseReportsStore } from "./store.js";
import * as svc from "./service.js";
import { rateLimitMiddleware, abuseRateLimits, userKey } from "../sessions/rate-limit.js";

const store = supabaseReportsStore();
const routes = new Hono<AppEnv>();

// Abuse coverage (SPEC §19): report/takedown spam, keyed by user id.
const reportLimit = rateLimitMiddleware({
  surface: "reports",
  rule: abuseRateLimits().reports,
  key: userKey,
});

/** POST /reports — file a content report. */
routes.post("/", requireAuth, reportLimit, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, CreateReportInput);
  const res = await svc.createReport(store, auth.userId, body);
  return c.json(res, 201);
});

/** GET /reports/mine — list the caller's own reports. */
routes.get("/mine", requireAuth, async (c) => {
  const auth = getAuth(c);
  const res = await svc.listMyReports(store, auth.userId);
  return c.json(res);
});

export default routes;
