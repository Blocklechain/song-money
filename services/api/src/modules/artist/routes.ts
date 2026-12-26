/**
 * Artist profile endpoints (SPEC §2B, §14). Owner-only CRUD over the single
 * artist profile attached to the authenticated account.
 *
 *   POST  /artist/profile   create (one per account)
 *   GET   /artist/profile   read own
 *   PATCH /artist/profile   update own
 */
import { Hono } from "hono";
import { AppError } from "@songmoney/shared";
import {
  ArtistProfileResponse,
  CreateArtistProfileRequest,
  UpdateArtistProfileRequest,
} from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, requireAuth } from "../../auth-middleware.js";
import { validateBody } from "../../validate.js";
import { db } from "../../db.js";
import { logger } from "../../logger.js";
import { partitionLinks, replaceLinks } from "../external-links/repo.js";
import {
  assertProfileExists,
  getArtistByUserId,
  requireArtistForUser,
  toArtistProfileDto,
  type ArtistRow,
} from "./repo.js";

const routes = new Hono<AppEnv>();

/** POST /artist/profile */
routes.post("/profile", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const body = await validateBody(c, CreateArtistProfileRequest);

  await assertProfileExists(userId);

  const existing = await getArtistByUserId(userId);
  if (existing) throw AppError.conflict("An artist profile already exists for this account");

  // Reject up front if any provided link is invalid (explicit, never silent).
  if (body.external_links?.length) {
    const { rejected } = partitionLinks(body.external_links);
    if (rejected.length) throw AppError.validation("One or more external links are invalid", rejected);
  }

  const insert = await db()
    .from("artist_profiles")
    .insert({ user_id: userId, display_name: body.display_name, bio: body.bio ?? null })
    .select("id, user_id, display_name, bio, suspended, created_at, updated_at")
    .single();
  if (insert.error || !insert.data) {
    throw AppError.internal(`artist_profiles insert failed: ${insert.error?.message ?? "no row"}`);
  }
  const row = insert.data as ArtistRow;

  // Flip is_artist on the profile (SPEC §14: one account, both capabilities).
  const flip = await db().from("profiles").update({ is_artist: true }).eq("id", userId);
  if (flip.error) logger().warn("failed to flip is_artist", { userId, error: flip.error.message });

  if (body.external_links?.length) {
    await replaceLinks("artist", row.id, body.external_links);
  }

  const dto = await toArtistProfileDto(row);
  const payload: ArtistProfileResponse = { profile: dto };
  return c.json(payload, 201);
});

/** GET /artist/profile */
routes.get("/profile", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const row = await getArtistByUserId(userId);
  if (!row) throw AppError.notFound("No artist profile for this account");
  const payload: ArtistProfileResponse = { profile: await toArtistProfileDto(row) };
  return c.json(payload);
});

/** PATCH /artist/profile */
routes.patch("/profile", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const body = await validateBody(c, UpdateArtistProfileRequest);
  const row = await requireArtistForUser(userId);

  if (body.external_links?.length) {
    const { rejected } = partitionLinks(body.external_links);
    if (rejected.length) throw AppError.validation("One or more external links are invalid", rejected);
  }

  const patch: Record<string, unknown> = {};
  if (body.display_name !== undefined) patch.display_name = body.display_name;
  if (body.bio !== undefined) patch.bio = body.bio;

  let updated = row;
  if (Object.keys(patch).length > 0) {
    const res = await db()
      .from("artist_profiles")
      .update(patch)
      .eq("id", row.id)
      .select("id, user_id, display_name, bio, suspended, created_at, updated_at")
      .single();
    if (res.error || !res.data) throw AppError.internal(`artist_profiles update failed: ${res.error?.message}`);
    updated = res.data as ArtistRow;
  }

  if (body.external_links !== undefined) {
    await replaceLinks("artist", row.id, body.external_links);
  }

  const payload: ArtistProfileResponse = { profile: await toArtistProfileDto(updated) };
  return c.json(payload);
});

export default routes;
