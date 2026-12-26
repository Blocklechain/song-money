/**
 * Moderation module — user-facing surface (SPEC §15). Mounted at `/moderation`.
 *
 *   POST   /moderation/reports           content report (any authenticated user)
 *   POST   /moderation/takedowns         copyright complaint / takedown intake
 *   POST   /moderation/blocks            block another user
 *   GET    /moderation/blocks            list the caller's blocks
 *   DELETE /moderation/blocks/:userId    unblock a user
 *
 * The protected ADMIN review of these reports/takedowns lives in the `admin`
 * module. All endpoints here require an authenticated principal (SPEC §14).
 */
import { Hono } from "hono";
import { AppError } from "@songmoney/shared";
import { CreateReportRequest, CreateTakedownRequest, Uuid } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { requireAuth, getAuth } from "../../auth-middleware.js";
import { validateBody, validate } from "../../validate.js";
import { supabaseModerationStore } from "./store.js";
import { CreateBlockRequest } from "./schemas.js";
import * as svc from "./service.js";

const store = supabaseModerationStore();
const routes = new Hono<AppEnv>();

/** POST /moderation/reports — file a content report. */
routes.post("/reports", requireAuth, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, CreateReportRequest);
  const res = await svc.createReport(store, auth.userId, body);
  return c.json(res, 201);
});

/** POST /moderation/takedowns — copyright complaint / takedown intake. */
routes.post("/takedowns", requireAuth, async (c) => {
  // Authentication is required (audit trail of who filed), but the claimant may
  // represent a third party — the sworn complaint fields carry the legal claim.
  getAuth(c);
  const body = await validateBody(c, CreateTakedownRequest);
  const res = await svc.createTakedown(store, body);
  return c.json(res, 201);
});

/** POST /moderation/blocks — block another user. */
routes.post("/blocks", requireAuth, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, CreateBlockRequest);
  const res = await svc.blockUser(store, auth.userId, body.blocked_user_id);
  return c.json(res, 201);
});

/** GET /moderation/blocks — list the caller's active blocks. */
routes.get("/blocks", requireAuth, async (c) => {
  const auth = getAuth(c);
  const res = await svc.listBlocks(store, auth.userId);
  return c.json(res);
});

/** DELETE /moderation/blocks/:userId — unblock a user. */
routes.delete("/blocks/:userId", requireAuth, async (c) => {
  const auth = getAuth(c);
  const userId = validate(Uuid, c.req.param("userId"));
  if (userId === auth.userId) throw AppError.badRequest("Invalid target");
  const res = await svc.unblockUser(store, auth.userId, userId);
  return c.json(res);
});

export default routes;
