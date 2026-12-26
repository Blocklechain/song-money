/**
 * services/api/src/storage — Cloudflare R2 storage client (S3 API) for private
 * masters + artwork + previews + charts, with a labeled local-dev adapter.
 * See ./README.md.
 */
export * from "./types.js";
export * from "./keys.js";
export { resolveStorageConfig } from "./config.js";
export type { ResolvedStorageConfig } from "./config.js";
export { createStorageClient, getStorage, setStorageClient } from "./factory.js";
export { R2StorageClient } from "./r2-client.js";
export { DevStorageClient } from "./dev-client.js";
export { presignUrl, uriEncode } from "./sigv4.js";
