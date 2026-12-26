/**
 * Storage client factory + process-wide singleton. Modules call `getStorage()`;
 * the client is lazily built on first use from the resolved config so the
 * server can boot (and the dev adapter can engage) without R2 credentials.
 */
import { createLogger } from "@songmoney/shared";
import { resolveStorageConfig, type ResolvedStorageConfig } from "./config.js";
import { DevStorageClient } from "./dev-client.js";
import { R2StorageClient } from "./r2-client.js";
import type { StorageClient } from "./types.js";

let instance: StorageClient | null = null;

export function createStorageClient(cfg: ResolvedStorageConfig): StorageClient {
  if (cfg.adapter === "r2" && cfg.r2) {
    return new R2StorageClient(cfg.r2);
  }
  if (cfg.dev) {
    return new DevStorageClient(cfg.dev);
  }
  throw new Error("Unresolvable storage configuration");
}

/** Lazily initialize and return the shared storage client. */
export function getStorage(): StorageClient {
  if (!instance) {
    const cfg = resolveStorageConfig();
    instance = createStorageClient(cfg);
    // One clear line at init so the active adapter is never a surprise.
    createLogger({ name: "api", level: "info" }).info("storage adapter initialized", {
      adapter: instance.adapter,
      dev: instance.adapter === "dev",
    });
  }
  return instance;
}

/** Test/boot override. */
export function setStorageClient(client: StorageClient | null): void {
  instance = client;
}
