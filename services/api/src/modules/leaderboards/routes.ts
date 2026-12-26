/**
 * LEADERBOARD endpoints (SPEC §16, §21 Phase 4), mounted at `/leaderboards`.
 *
 *   GET  /leaderboards                    ranked page (global / song / difficulty)
 *   GET  /leaderboards/players/:handle     public player profile
 *   POST /leaderboards/moderation          admin flag/remove/restore an entry
 *
 * The read endpoints are PUBLIC (they power the read-only leaderboard website,
 * SPEC §2C) — flagged/removed entries are already hidden by the store. The
 * moderation endpoint requires an authenticated ADMIN (shared `requireAdmin`).
 */
import { Hono, type Context } from "hono";
import { LeaderboardModerationRequest, LeaderboardQuery, Username } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, optionalAuth } from "../../auth-middleware.js";
import { validate, validateBody, validateQuery } from "../../validate.js";
import { requireAdmin, supabaseAdminAuthorizer } from "../admin/authz.js";
import { getLeaderboard, getPlayerProfile } from "./service.js";
import { moderateEntry } from "./moderation.js";
import { supabaseLeaderboardStore } from "./store.js";

const routes = new Hono<AppEnv>();
const adminGate = requireAdmin(supabaseAdminAuthorizer());

/** GET /leaderboards — ranked page for a scope. Optional auth drives block honoring. */
routes.get("/", optionalAuth, async (c) => {
  const query = validateQuery(c, LeaderboardQuery);
  const viewerId = c.get("auth")?.userId ?? null;
  return c.json(await getLeaderboard(query, viewerId));
});

/**
 * GET /leaderboards/players/:handle — public player profile.
 * `/player/:handle` (singular) is accepted as an alias so either spelling works.
 * Optional auth so a mutual block hides the profile from the viewer (SPEC §15).
 */
async function playerProfileHandler(c: Context<AppEnv>) {
  const handle = validate(Username, c.req.param("handle"));
  const viewerId = c.get("auth")?.userId ?? null;
  return c.json(await getPlayerProfile(handle, viewerId));
}
routes.get("/players/:handle", optionalAuth, playerProfileHandler);
routes.get("/player/:handle", optionalAuth, playerProfileHandler);

/** POST /leaderboards/moderation — admin flag/unflag/remove/restore an entry. */
routes.post("/moderation", adminGate, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, LeaderboardModerationRequest);
  const res = await moderateEntry(supabaseLeaderboardStore(), auth.userId, body.submission_id, body.action, body.notes);
  return c.json(res);
});

export default routes;
