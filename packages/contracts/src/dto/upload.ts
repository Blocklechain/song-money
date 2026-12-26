/**
 * Upload presign DTOs (SPEC §15, §20). The client requests a presigned R2 URL
 * and PUTs the bytes directly to storage (resumable where the client supports
 * it); the API never proxies large uploads. Size/type are enforced before a
 * URL is issued (limits are env-driven, see .env.example).
 */
import { z } from "zod";
import { Uuid, IsoTimestamp } from "../common.js";

/** What kind of asset is being uploaded. */
export const UploadAssetKind = z.enum(["master", "artwork"]);
export type UploadAssetKind = z.infer<typeof UploadAssetKind>;

/** POST /uploads/presign */
export const PresignUploadRequest = z.object({
  kind: UploadAssetKind,
  file_name: z.string().min(1).max(256),
  content_type: z.string().min(1).max(128),
  size_bytes: z.number().int().min(1),
  /** Client-computed sha-256 for dedupe (SPEC §20); optional. */
  content_hash: z
    .string()
    .regex(/^[0-9a-f]{64}$/)
    .optional(),
});
export type PresignUploadRequest = z.infer<typeof PresignUploadRequest>;

/** POST /uploads/presign response — a direct-to-R2 PUT target. */
export const PresignUploadResponse = z.object({
  asset_id: Uuid,
  /** Presigned PUT URL. */
  upload_url: z.string().url(),
  /** HTTP method for the upload (always PUT for single-part). */
  method: z.literal("PUT"),
  /** Headers the client MUST send with the PUT (e.g. Content-Type). */
  required_headers: z.record(z.string()),
  /** The private storage key the asset will live under. */
  storage_key: z.string().min(1),
  expires_at: IsoTimestamp,
  /** True when an identical content_hash already exists (client may skip PUT). */
  deduplicated: z.boolean().default(false),
});
export type PresignUploadResponse = z.infer<typeof PresignUploadResponse>;
