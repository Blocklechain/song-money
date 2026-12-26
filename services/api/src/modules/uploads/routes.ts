/**
 * Upload endpoints (SPEC §15, §20).
 *
 *   POST /uploads/presign          issue a direct-to-R2 presigned PUT
 *   PUT  /uploads/_dev/objects/:key dev-adapter object sink (local stand-in)
 *   GET  /uploads/_dev/objects/:key dev-adapter object source
 *
 * The API never proxies large production uploads: the client PUTs bytes
 * straight to R2 with the presigned URL. Size/type are validated (env-driven)
 * BEFORE a URL is issued. The `_dev/objects` routes exist ONLY for the labeled
 * local-dev storage adapter (SPEC §24) and 404 under the R2 adapter.
 */
import { Hono } from "hono";
import { AppError, uuid } from "@songmoney/shared";
import { PresignUploadRequest, type PresignUploadResponse } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, requireAuth } from "../../auth-middleware.js";
import { validateBody } from "../../validate.js";
import { db } from "../../db.js";
import { logger } from "../../logger.js";
import { buildUploadKey, DevStorageClient, getStorage } from "../../storage/index.js";
import { requireArtistForUser } from "../artist/repo.js";
import { checkUpload, loadUploadLimits } from "./limits.js";
import { rateLimitMiddleware, abuseRateLimits, userKey } from "../sessions/rate-limit.js";

const routes = new Hono<AppEnv>();

// Abuse coverage (SPEC §19): upload presign is expensive (storage + row churn),
// keyed by user id (after requireAuth).
const uploadLimit = rateLimitMiddleware({
  surface: "uploads",
  rule: abuseRateLimits().uploads,
  key: userKey,
});

/** POST /uploads/presign */
routes.post("/presign", requireAuth, uploadLimit, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const body = await validateBody(c, PresignUploadRequest);

  const limits = loadUploadLimits();
  const check = checkUpload(
    { kind: body.kind, contentType: body.content_type, sizeBytes: body.size_bytes },
    limits,
  );
  if (!check.valid) {
    throw AppError.validation(check.detail, { reason: check.reason });
  }

  const storage = getStorage();

  // Content-hash dedupe (SPEC §20): reuse an already-uploaded, not-yet-linked
  // asset of the same artist/kind/hash so the client can skip the PUT.
  if (body.content_hash) {
    const { data, error } = await db()
      .from("song_assets")
      .select("id, storage_key, content_type")
      .eq("artist_id", artist.id)
      .eq("kind", body.kind)
      .eq("content_hash", body.content_hash)
      .eq("uploaded", true)
      .is("song_id", null)
      .limit(1)
      .maybeSingle();
    if (error) throw AppError.internal(`dedupe lookup failed: ${error.message}`);
    if (data) {
      const presigned = await storage.presignPut({
        key: data.storage_key as string,
        contentType: body.content_type,
      });
      const payload: PresignUploadResponse = {
        asset_id: data.id as string,
        upload_url: presigned.url,
        method: "PUT",
        required_headers: presigned.headers,
        storage_key: data.storage_key as string,
        expires_at: presigned.expiresAt,
        deduplicated: true,
      };
      return c.json(payload);
    }
  }

  const assetId = uuid();
  const storageKey = buildUploadKey({
    artistId: artist.id,
    kind: body.kind,
    assetId,
    fileName: body.file_name,
  });

  const insert = await db()
    .from("song_assets")
    .insert({
      id: assetId,
      song_id: null,
      artist_id: artist.id,
      kind: body.kind,
      storage_key: storageKey,
      content_type: body.content_type,
      size_bytes: body.size_bytes,
      content_hash: body.content_hash ?? null,
      uploaded: false,
    })
    .select("id")
    .single();
  if (insert.error) throw AppError.internal(`song_assets insert failed: ${insert.error.message}`);

  const presigned = await storage.presignPut({ key: storageKey, contentType: body.content_type });
  const payload: PresignUploadResponse = {
    asset_id: assetId,
    upload_url: presigned.url,
    method: "PUT",
    required_headers: presigned.headers,
    storage_key: storageKey,
    expires_at: presigned.expiresAt,
    deduplicated: false,
  };
  logger().info("issued upload presign", { adapter: storage.adapter, kind: body.kind, assetId });
  return c.json(payload);
});

// --- Dev-adapter object sink/source (SPEC §24) -------------------------------
// These make the full upload path runnable locally without R2. They are gated
// to the dev adapter and reject tampered/expired links via the HMAC token.

function devStorageOr404(): DevStorageClient {
  const storage = getStorage();
  if (!(storage instanceof DevStorageClient)) {
    throw AppError.notFound("Dev object route is only available under the dev storage adapter");
  }
  return storage;
}

function devParams(c: { req: { query: (k: string) => string | undefined } }): { exp: number; sig: string } {
  const exp = Number.parseInt(c.req.query("exp") ?? "", 10);
  const sig = c.req.query("sig") ?? "";
  if (!Number.isFinite(exp) || !sig) throw AppError.unauthorized("Missing dev storage token");
  return { exp, sig };
}

routes.put("/_dev/objects/:key", async (c) => {
  const storage = devStorageOr404();
  const key = c.req.param("key");
  const { exp, sig } = devParams(c);
  storage.verify("PUT", key, exp, sig);

  const contentType = c.req.header("content-type") ?? "application/octet-stream";
  const bytes = Buffer.from(await c.req.arrayBuffer());
  await storage.putObject(key, bytes, contentType);

  // Best-effort: reflect the completed upload on the asset row.
  const upd = await db()
    .from("song_assets")
    .update({ uploaded: true, size_bytes: bytes.length })
    .eq("storage_key", key);
  if (upd.error) logger().warn("dev upload: asset flag update failed", { key, error: upd.error.message });

  return c.json({ ok: true, bytes: bytes.length });
});

routes.get("/_dev/objects/:key", async (c) => {
  const storage = devStorageOr404();
  const key = c.req.param("key");
  const { exp, sig } = devParams(c);
  storage.verify("GET", key, exp, sig);

  const obj = await storage.getObject(key);
  if (!obj) throw AppError.notFound("Object not found");
  c.header("Content-Type", obj.contentType);
  return c.body(obj.body);
});

export default routes;
