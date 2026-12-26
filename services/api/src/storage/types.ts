/**
 * Storage client contract (SPEC §17 storage). The API is the only issuer of R2
 * presigned URLs. Masters are PRIVATE; derived assets (transcoded audio,
 * previews, charts, artwork) are served via signed/CDN URLs. Two adapters
 * implement this interface: `r2` (production, SigV4 against Cloudflare R2) and
 * `dev` (a clearly-labeled local-filesystem stand-in — SPEC §24: never a silent
 * mock).
 */

/** Which concrete adapter is active. */
export type StorageAdapter = "r2" | "dev";

/** Logical asset categories (map onto DATA_MODEL song_assets.kind + chart). */
export type StorageAssetKind = "master" | "artwork" | "transcoded_audio" | "preview" | "chart";

/** A presigned upload target handed to a client for a direct PUT. */
export interface PresignedUpload {
  url: string;
  method: "PUT";
  /** Headers the client MUST send with the PUT. */
  headers: Record<string, string>;
  expiresAt: string;
}

/** A presigned download URL for a private object. */
export interface PresignedDownload {
  url: string;
  expiresAt: string;
}

/** Result of a HEAD/stat on a stored object. */
export interface ObjectStat {
  exists: boolean;
  sizeBytes: number | null;
  contentType: string | null;
}

export interface PresignPutArgs {
  key: string;
  contentType: string;
  /** Optional override of the configured presign TTL. */
  expiresInSeconds?: number;
}

export interface PresignGetArgs {
  key: string;
  expiresInSeconds?: number;
  /** Force a response Content-Type (R2 supports response-content-type). */
  responseContentType?: string;
}

/**
 * The storage client used by the API. All keys are relative object keys inside
 * the configured private bucket (no leading slash).
 */
export interface StorageClient {
  readonly adapter: StorageAdapter;
  /** Presigned direct-to-storage PUT (client uploads the bytes, not the API). */
  presignPut(args: PresignPutArgs): Promise<PresignedUpload>;
  /** Presigned GET for a private object. */
  presignGet(args: PresignGetArgs): Promise<PresignedDownload>;
  /** HEAD an object to confirm an upload completed and read its size/type. */
  stat(key: string): Promise<ObjectStat>;
  /** Server-side write (e.g. the chart JSON produced by the pipeline). */
  putObject(key: string, body: Buffer | string, contentType: string): Promise<void>;
  /** Server-side read (dev object route, tests). */
  getObject(key: string): Promise<{ body: Buffer; contentType: string } | null>;
  /**
   * Public CDN URL for a derived asset when a public base is configured;
   * otherwise null (caller falls back to presignGet). Masters never resolve.
   */
  publicUrl(key: string): string | null;
}

export interface R2Config {
  accountId: string;
  accessKeyId: string;
  secretAccessKey: string;
  endpoint: string;
  bucket: string;
  publicBaseUrl: string | undefined;
  presignTtlSeconds: number;
}

export interface DevStorageConfig {
  /** Local directory the dev adapter writes objects into. */
  dir: string;
  bucket: string;
  publicBaseUrl: string | undefined;
  presignTtlSeconds: number;
  /** Base URL of the API, used to build dev presigned-object URLs. */
  apiBaseUrl: string;
  /** HMAC secret for dev presign tokens (derived if unset). */
  signingSecret: string;
}
