/**
 * ARTIST CAMPAIGN endpoints (SPEC §11), mounted at `/campaigns`.
 *
 *   GET   /campaigns                 public active/expired campaigns (discovery)
 *   GET   /campaigns/mine            the caller's own campaigns (artist, any state)
 *   GET   /campaigns/:id             one campaign (public if active/expired; owner sees any)
 *   POST  /campaigns/quick           Quick Campaign Maker            (artist)  [build-agent seam]
 *   POST  /campaigns/advanced        Advanced Console                (artist)  [build-agent seam]
 *   PATCH /campaigns/:id/schedule    reschedule / archive            (artist)  [build-agent seam]
 *   POST  /campaigns/:id/featured-request  ask an admin to feature   (artist)  [build-agent seam]
 *
 * READS are live and server-authoritative: the effective status is derived from
 * the SERVER clock on every read (SPEC §11), never trusted from a client. WRITES
 * validate + delegate to the atomic 0009 RPC seams the campaigns-api build agent
 * fills (admin approval of a featured request lives in the admin module). There
 * is NO endpoint that sets effective status, `featured`, or participation totals.
 */
import { Hono } from "hono";
import { z } from "zod";
import {
  AdvancedCampaignInput,
  QuickCampaignInput,
  UpdateCampaignScheduleInput,
} from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, optionalAuth, requireAuth } from "../../auth-middleware.js";
import { validate, validateBody } from "../../validate.js";
import { getArtistByUserId, requireArtistForUser } from "../artist/repo.js";
import {
  createAdvancedCampaign,
  createQuickCampaign,
  getCampaignDetail,
  getCampaignLeaderboard,
  listArtistCampaigns,
  listPublicCampaigns,
  requestFeaturedPlacement,
  updateCampaignSchedule,
} from "./service.js";

const routes = new Hono<AppEnv>();
const IdParam = z.string().uuid("invalid campaign id");
const LimitQuery = z.coerce.number().int().min(1).max(100).default(20);

/** GET /campaigns — public discovery list. */
routes.get("/", async (c) => {
  const limit = validate(LimitQuery, c.req.query("limit"));
  const cursor = c.req.query("cursor") ?? null;
  return c.json(await listPublicCampaigns(limit, cursor));
});

/** GET /campaigns/mine — the authenticated artist's own campaigns. */
routes.get("/mine", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const limit = validate(LimitQuery, c.req.query("limit"));
  const cursor = c.req.query("cursor") ?? null;
  return c.json(await listArtistCampaigns(artist.id, limit, cursor));
});

/** GET /campaigns/:id — one campaign; owner sees non-public lifecycles. */
routes.get("/:id", optionalAuth, async (c) => {
  const id = validate(IdParam, c.req.param("id"));
  const auth = c.get("auth");
  const viewerArtistId = auth ? (await getArtistByUserId(auth.userId))?.id ?? null : null;
  return c.json(await getCampaignDetail(id, viewerArtistId));
});

/** GET /campaigns/:id/leaderboard — campaign-scoped leaderboard (SPEC §11). */
routes.get("/:id/leaderboard", optionalAuth, async (c) => {
  const id = validate(IdParam, c.req.param("id"));
  const auth = c.get("auth");
  const viewerArtistId = auth ? (await getArtistByUserId(auth.userId))?.id ?? null : null;
  const limit = validate(LimitQuery, c.req.query("limit"));
  const cursor = c.req.query("cursor") ?? null;
  return c.json(await getCampaignLeaderboard(id, viewerArtistId, limit, cursor));
});

/** POST /campaigns/quick — Quick Campaign Maker (artist). */
routes.post("/quick", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const body = await validateBody(c, QuickCampaignInput);
  return c.json(await createQuickCampaign(artist.id, body));
});

/** POST /campaigns/advanced — Advanced Console (artist). */
routes.post("/advanced", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const body = await validateBody(c, AdvancedCampaignInput);
  return c.json(await createAdvancedCampaign(artist.id, body));
});

/** PATCH /campaigns/:id/schedule — reschedule / archive (artist, owner). */
routes.patch("/:id/schedule", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const id = validate(IdParam, c.req.param("id"));
  const body = await validateBody(c, UpdateCampaignScheduleInput);
  return c.json(await updateCampaignSchedule(artist.id, id, body));
});

/** POST /campaigns/:id/featured-request — ask an admin to feature (artist). */
routes.post("/:id/featured-request", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const id = validate(IdParam, c.req.param("id"));
  const body = await validateBody(c, z.object({ note: z.string().max(2000).nullable().default(null) }));
  return c.json(await requestFeaturedPlacement(artist.id, id, body.note));
});

export default routes;
