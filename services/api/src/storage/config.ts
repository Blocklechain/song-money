/**
 * Storage configuration, resolved from the environment. Picks the production R2
 * adapter when all R2 credentials are present, otherwise the labeled local-dev
 * adapter (SPEC §24). Read directly from env (via @songmoney/shared typed
 * readers) so the storage layer is self-contained and the dev adapter can
 * engage even when R2_* are unset.
 */
import { join } from "node:path";
import { int, optionalStr, str } from "@songmoney/shared";
import type { DevStorageConfig, R2Config, StorageAdapter } from "./types.js";

export interface ResolvedStorageConfig {
  adapter: StorageAdapter;
  r2: R2Config | null;
  dev: DevStorageConfig | null;
}

/** True only when every R2 credential required to sign a request is present. */
function hasR2Credentials(): boolean {
  return Boolean(
    optionalStr("R2_ACCOUNT_ID") &&
      optionalStr("R2_ACCESS_KEY_ID") &&
      optionalStr("R2_SECRET_ACCESS_KEY") &&
      optionalStr("R2_ENDPOINT"),
  );
}

export function resolveStorageConfig(): ResolvedStorageConfig {
  const bucket = str("R2_BUCKET", "songmoney-rhythm-dev");
  const publicBaseUrl = optionalStr("R2_PUBLIC_BASE_URL");
  const presignTtlSeconds = int("R2_PRESIGN_TTL_SECONDS", 900);

  if (hasR2Credentials()) {
    return {
      adapter: "r2",
      r2: {
        accountId: optionalStr("R2_ACCOUNT_ID")!,
        accessKeyId: optionalStr("R2_ACCESS_KEY_ID")!,
        secretAccessKey: optionalStr("R2_SECRET_ACCESS_KEY")!,
        endpoint: optionalStr("R2_ENDPOINT")!,
        bucket,
        publicBaseUrl,
        presignTtlSeconds,
      },
      dev: null,
    };
  }

  return {
    adapter: "dev",
    r2: null,
    dev: {
      dir: optionalStr("DEV_STORAGE_DIR") ?? join(process.cwd(), ".dev-storage"),
      bucket,
      publicBaseUrl,
      presignTtlSeconds,
      apiBaseUrl: str("API_BASE_URL", "http://localhost:8787"),
      // Stable per-deployment secret; falls back to a dev constant so links
      // survive restarts in local development.
      signingSecret: optionalStr("SUPABASE_SERVICE_ROLE_KEY") ?? "songmoney-dev-storage-secret",
    },
  };
}
