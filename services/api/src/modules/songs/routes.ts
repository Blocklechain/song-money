/**
 * Song endpoints (SPEC §6, §15, §18).
 *
 *   POST /songs                     create a song from an uploaded master
 *   POST /songs/bulk                bulk / super-upload (same pipeline)
 *   GET  /songs                     list the artist's own songs (paginated)
 *   GET  /songs/:id                 full detail for an owned song
 *   POST /songs/:id/external-links  replace a song's public discovery links
 *
 * A rights attestation is MANDATORY on create (SPEC §15) and recorded
 * immutably. An upload token is RESERVED (not consumed) on create; it is
 * consumed only when the song reaches `published` (SPEC §10).
 */
import { Hono } from "hono";
import { z } from "zod";
import { AppError } from "@songmoney/shared";
import {
  BulkUploadRequest,
  CreateSongRequest,
  SetExternalLinksRequest,
  type CreateSongResponse,
  type ExternalLinksResponse,
} from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, requireAuth } from "../../auth-middleware.js";
import { validate, validateBody, validateQuery } from "../../validate.js";
import { db } from "../../db.js";
import { partitionLinks, replaceLinks } from "../external-links/repo.js";
import { requireArtistForUser } from "../artist/repo.js";
import { createSong } from "./repo.js";
import { createBulkUpload } from "./bulk.js";
import { assertCanReserve } from "./reservations.js";
import { assertUploadTermsAccepted } from "./terms-gate.js";
import { rateLimitMiddleware, abuseRateLimits, userKey } from "../sessions/rate-limit.js";

// Abuse coverage (SPEC §19): creating a song (single + bulk) is expensive
// (asset linking + pipeline enqueue), keyed by user id (after requireAuth).
const uploadLimit = rateLimitMiddleware({
  surface: "uploads",
  rule: abuseRateLimits().uploads,
  key: userKey,
});
import { getSongDetail, listSongs } from "./read.js";
import { ListSongsQuery } from "./dto.js";

const routes = new Hono<AppEnv>();

const SongIdParam = z.string().uuid("invalid song id");

function attribution(c: { req: { header: (k: string) => string | undefined } }): {
  ip: string | null;
  userAgent: string | null;
} {
  const fwd = c.req.header("x-forwarded-for");
  const ip = fwd ? (fwd.split(",")[0]?.trim() ?? null) : null;
  return { ip, userAgent: c.req.header("user-agent") ?? null };
}

/** POST /songs */
routes.post("/", requireAuth, uploadLimit, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const body = await validateBody(c, CreateSongRequest);

  // Terms gate (SPEC §15): a mandatory upload requirement — the uploading artist
  // must have accepted the current Terms + Privacy versions. Re-gates on a bump.
  await assertUploadTermsAccepted(userId);

  // Reject up front if any provided external link is invalid (never silent).
  if (body.external_links?.length) {
    const { rejected } = partitionLinks(body.external_links);
    if (rejected.length) throw AppError.validation("One or more external links are invalid", rejected);
  }

  // Reserve exactly one upload token (logical; no ledger write — SPEC §10).
  await assertCanReserve(userId, artist.id, 1);

  const created: CreateSongResponse = await createSong({
    artist,
    title: body.title,
    genre: body.genre,
    masterAssetId: body.master_asset_id,
    artworkAssetId: body.artwork_asset_id,
    visualizer: body.visualizer,
    rights: body.rights,
    externalLinks: body.external_links,
    attribution: attribution(c),
  });
  return c.json(created, 201);
});

/** POST /songs/bulk */
routes.post("/bulk", requireAuth, uploadLimit, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const body = await validateBody(c, BulkUploadRequest);
  // Terms gate (SPEC §15) — same mandatory requirement as the single-upload path.
  await assertUploadTermsAccepted(userId);
  const result = await createBulkUpload(userId, artist, body, attribution(c));
  return c.json(result, 201);
});

/** GET /songs */
routes.get("/", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const query = validateQuery(c, ListSongsQuery);
  return c.json(await listSongs(artist, query));
});

/** GET /songs/:id */
routes.get("/:id", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const songId = validate(SongIdParam, c.req.param("id"));
  return c.json(await getSongDetail(artist, songId));
});

/** POST /songs/:id/external-links */
routes.post("/:id/external-links", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const songId = validate(SongIdParam, c.req.param("id"));
  const body = await validateBody(c, SetExternalLinksRequest);

  // Ownership: the song must belong to the caller.
  const owner = await db().from("songs").select("artist_id").eq("id", songId).maybeSingle();
  if (owner.error) throw AppError.internal(`song owner read failed: ${owner.error.message}`);
  if (!owner.data || owner.data.artist_id !== artist.id) throw AppError.notFound("Song not found");

  const { links, rejected } = await replaceLinks("song", songId, body.links);
  const payload: ExternalLinksResponse = { song_id: songId, links, rejected };
  return c.json(payload);
});

export default routes;
