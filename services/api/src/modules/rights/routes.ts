/**
 * Rights module — moderation-eligibility gate (SPEC §15, §18 step 13). Mounted
 * at `/rights`.
 *
 *   GET /rights/songs/:songId/eligibility   is this song clear to publish?
 *
 * This endpoint is called by the upload pipeline (services/chart-worker) BEFORE
 * a song advances to publication, and by the admin console. It is TRUSTED-caller
 * only: the `X-Internal-Key` header (matching `INTERNAL_API_KEY`) for the
 * worker, or an authenticated admin. It is never public (a song's moderation
 * state is not player-facing). The decision logic is also exported from
 * `service.ts` so the TS API can call it in-process without an HTTP round-trip.
 */
import { Hono } from "hono";
import { Uuid } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { validate } from "../../validate.js";
import { supabaseAdminAuthorizer, requireInternalOrAdmin } from "../admin/authz.js";
import { supabaseEligibilityStore } from "./store.js";
import { checkModerationEligibility } from "./service.js";

const store = supabaseEligibilityStore();
const authorizer = supabaseAdminAuthorizer();

const routes = new Hono<AppEnv>();

// Trusted internal (pipeline) or admin only.
routes.use("*", requireInternalOrAdmin(authorizer));

/** GET /rights/songs/:songId/eligibility — moderation-eligibility decision. */
routes.get("/songs/:songId/eligibility", async (c) => {
  const songId = validate(Uuid, c.req.param("songId"));
  const result = await checkModerationEligibility(store, songId);
  return c.json(result);
});

export default routes;
