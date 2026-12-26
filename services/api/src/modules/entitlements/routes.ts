/**
 * Entitlement + artist-publish endpoints (SPEC §10), mounted at `/entitlements`.
 *
 *   GET  /entitlements                              the caller's super-upload entitlements
 *   GET  /entitlements/publish-eligibility/:songId  can this artist publish; does it cost a token?
 *   POST /entitlements/publish                      consume a token and publish a ready song
 *
 * Publish consumes an upload token EXACTLY ONCE per song (SPEC §10); a failed
 * song never reaches publish, so a token is never lost to failed processing.
 */
import { Hono } from "hono";
import { z } from "zod";
import { PublishRequest } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, requireAuth } from "../../auth-middleware.js";
import { validate, validateBody } from "../../validate.js";
import { requireArtistForUser } from "../artist/repo.js";
import { getPublishEligibility, listSuperUploadEntitlements, publishSong } from "./service.js";

const routes = new Hono<AppEnv>();

const SongIdParam = z.string().uuid("invalid song id");

/** GET /entitlements */
routes.get("/", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const entitlements = await listSuperUploadEntitlements(userId);
  return c.json({ entitlements });
});

/** GET /entitlements/publish-eligibility/:songId */
routes.get("/publish-eligibility/:songId", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const songId = validate(SongIdParam, c.req.param("songId"));
  return c.json(await getPublishEligibility(userId, artist, songId));
});

/** POST /entitlements/publish */
routes.post("/publish", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const body = await validateBody(c, PublishRequest);
  return c.json(await publishSong(userId, artist, body.song_id));
});

export default routes;
