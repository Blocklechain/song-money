/**
 * Public catalog endpoints (SPEC §8), mounted at `/catalog`.
 *
 *   GET /catalog              browse / search / filter / sort published songs
 *   GET /catalog/:id          full public detail for one published song
 *   GET /catalog/:id/preview  the artist-uploaded preview clip reference
 *
 * Auth is OPTIONAL: anyone can browse, and when a valid token is present the
 * per-song unlock status reflects the caller. Only published, non-suspended
 * songs are ever returned.
 */
import { Hono } from "hono";
import { z } from "zod";
import { CatalogQuery } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { optionalAuth } from "../../auth-middleware.js";
import { validate, validateQuery } from "../../validate.js";
import { getCatalogSongDetail, getSongPreview, listCatalog } from "./service.js";

const routes = new Hono<AppEnv>();

const SongIdParam = z.string().uuid("invalid song id");

/** GET /catalog */
routes.get("/", optionalAuth, async (c) => {
  const userId = c.get("auth")?.userId ?? null;
  const query = validateQuery(c, CatalogQuery);
  return c.json(await listCatalog(userId, query));
});

/** GET /catalog/:id */
routes.get("/:id", optionalAuth, async (c) => {
  const userId = c.get("auth")?.userId ?? null;
  const songId = validate(SongIdParam, c.req.param("id"));
  return c.json(await getCatalogSongDetail(userId, songId));
});

/** GET /catalog/:id/preview */
routes.get("/:id/preview", async (c) => {
  const songId = validate(SongIdParam, c.req.param("id"));
  return c.json(await getSongPreview(songId));
});

export default routes;
