/**
 * Admin module — protected moderation backend (SPEC §15). Mounted at `/admin`.
 * EVERY route requires an authenticated admin principal (role-based gate,
 * `requireAdmin`). Non-admins receive 403; unauthenticated callers 401.
 *
 *   GET    /admin/reports                      review reports (filter ?status=)
 *   GET    /admin/reports/:id                  report detail
 *   POST   /admin/reports/:id/review           resolve a report (status + note)
 *   POST   /admin/reports/:id/decide           decide a report + enforce (atomic)
 *   GET    /admin/takedowns                    review copyright requests
 *   GET    /admin/takedowns/:id                takedown detail
 *   POST   /admin/takedowns/:id/decide         decide a takedown (status)
 *   POST   /admin/songs/:id/remove             hard takedown  (status=removed)
 *   POST   /admin/songs/:id/unpublish          hide           (status=unpublished)
 *   POST   /admin/songs/:id/restore            restore removed content
 *   POST   /admin/artists/:id/suspend          suspend account
 *   POST   /admin/artists/:id/restore          restore (un-suspend) account
 *   POST   /admin/users/:id/block              block a user (audit)
 *   GET    /admin/campaigns                    review campaigns (filter ?status=)
 *   POST   /admin/campaigns/:id/unpublish      hide a campaign (moderation)
 *   POST   /admin/campaigns/:id/restore        restore a hidden campaign
 *   POST   /admin/campaigns/:id/feature        approve featured placement
 *   DELETE /admin/campaigns/:id/feature        revoke featured placement
 *   POST   /admin/featured-requests/decide     decide an artist's featured request
 *   GET    /admin/actions                      moderation history (audit trail)
 */
import { Hono } from "hono";
import type { Context } from "hono";
import { Uuid, FeaturedPlacementDecisionInput, ReportDecision } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth } from "../../auth-middleware.js";
import { validate, validateBody, validateQuery } from "../../validate.js";
import { supabaseAdminStore } from "./store.js";
import { supabaseAdminAuthorizer, requireAdmin } from "./authz.js";
import {
  AdminListQuery,
  ActionLogQuery,
  ActionNote,
  ReviewReportRequest,
  TakedownDecisionRequest,
} from "./schemas.js";
import * as svc from "./service.js";

const store = supabaseAdminStore();
const authorizer = supabaseAdminAuthorizer();

const routes = new Hono<AppEnv>();

// Role-based gate on the entire module (SPEC §14, §15).
routes.use("*", requireAdmin(authorizer));

function pathId(c: Context<AppEnv>, name: string): string {
  return validate(Uuid, c.req.param(name));
}

// --- Reports ----------------------------------------------------------------

routes.get("/reports", async (c) => {
  const q = validateQuery(c, AdminListQuery);
  return c.json(await svc.listReports(store, q));
});

routes.get("/reports/:id", async (c) => {
  return c.json(await svc.getReport(store, pathId(c, "id")));
});

routes.post("/reports/:id/review", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ReviewReportRequest);
  const res = await svc.reviewReport(store, actor.userId, pathId(c, "id"), body.status, body.notes);
  return c.json(res);
});

// Decide a queued report WITH enforcement in one step (SPEC §15, §18). On
// `actioned` + a song/campaign action this unpublishes/removes atomically via
// the moderation_takedown RPC and flips the report; on `dismissed` it closes
// the report. Service-role only (whole module is admin-gated).
routes.post("/reports/:id/decide", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ReportDecision);
  const res = await svc.decideReport(store, actor.userId, pathId(c, "id"), body);
  return c.json(res);
});

// --- Takedowns --------------------------------------------------------------

routes.get("/takedowns", async (c) => {
  const q = validateQuery(c, AdminListQuery);
  return c.json(await svc.listTakedowns(store, q));
});

routes.get("/takedowns/:id", async (c) => {
  return c.json(await svc.getTakedown(store, pathId(c, "id")));
});

routes.post("/takedowns/:id/decide", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, TakedownDecisionRequest);
  const res = await svc.decideTakedown(store, actor.userId, pathId(c, "id"), body.status);
  return c.json(res);
});

// --- Songs: remove / unpublish / restore ------------------------------------

routes.post("/songs/:id/remove", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ActionNote);
  const res = await svc.setSongRemoval(store, actor.userId, pathId(c, "id"), "removed", body.notes);
  return c.json(res);
});

routes.post("/songs/:id/unpublish", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ActionNote);
  const res = await svc.setSongRemoval(store, actor.userId, pathId(c, "id"), "unpublished", body.notes);
  return c.json(res);
});

routes.post("/songs/:id/restore", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ActionNote);
  const res = await svc.restoreSong(store, actor.userId, pathId(c, "id"), body.notes);
  return c.json(res);
});

// --- Artists (accounts): suspend / restore ----------------------------------

routes.post("/artists/:id/suspend", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ActionNote);
  const res = await svc.suspendArtist(store, actor.userId, pathId(c, "id"), body.notes);
  return c.json(res);
});

routes.post("/artists/:id/restore", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ActionNote);
  const res = await svc.restoreArtist(store, actor.userId, pathId(c, "id"), body.notes);
  return c.json(res);
});

// --- Users: admin block -----------------------------------------------------

routes.post("/users/:id/block", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ActionNote);
  const res = await svc.adminBlockUser(store, actor.userId, pathId(c, "id"), body.notes);
  return c.json(res);
});

// --- Campaigns: review + featured placement ---------------------------------

routes.get("/campaigns", async (c) => {
  const q = validateQuery(c, AdminListQuery);
  return c.json(await svc.listCampaigns(store, q));
});

// Moderation takedown of a campaign (SPEC §15): hide it from public reads via
// `campaigns.moderation_hidden` (atomic RPC + audit). Restore reverses it.
routes.post("/campaigns/:id/unpublish", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ActionNote);
  const res = await svc.unpublishCampaign(store, actor.userId, pathId(c, "id"), body.notes);
  return c.json(res);
});

routes.post("/campaigns/:id/restore", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ActionNote);
  const res = await svc.restoreCampaign(store, actor.userId, pathId(c, "id"), body.notes);
  return c.json(res);
});

routes.post("/campaigns/:id/feature", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, ActionNote);
  const res = await svc.setCampaignFeatured(store, actor.userId, pathId(c, "id"), true, body.notes);
  return c.json(res);
});

routes.delete("/campaigns/:id/feature", async (c) => {
  const actor = getAuth(c);
  const res = await svc.setCampaignFeatured(store, actor.userId, pathId(c, "id"), false);
  return c.json(res);
});

// Decide an artist's featured-placement request (approve → flips featured true;
// deny → leaves it false). Service-role only (the whole module is admin-gated).
routes.post("/featured-requests/decide", async (c) => {
  const actor = getAuth(c);
  const body = await validateBody(c, FeaturedPlacementDecisionInput);
  const res = await svc.decideFeaturedPlacement(store, actor.userId, body);
  return c.json(res);
});

// --- Moderation history -----------------------------------------------------

routes.get("/actions", async (c) => {
  const q = validateQuery(c, ActionLogQuery);
  return c.json(
    await svc.listModerationHistory(store, {
      limit: q.limit,
      cursor: q.cursor,
      targetId: q.target_id,
    }),
  );
});

export default routes;
