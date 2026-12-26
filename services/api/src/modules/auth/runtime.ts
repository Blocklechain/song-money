/**
 * Auth-module runtime wiring. Builds the backend, stores and services ONCE from
 * the module config + the shared service-role Supabase client, and caches them.
 *
 * Backend selection is explicit (`AUTH_BACKEND`): `supabase` for production,
 * `memory` for the labeled development adapter. When the memory adapter is
 * selected the Supabase client is never touched, so the module runs with no
 * production credentials. Tests build their own runtime via `createAuthRuntime`
 * with injected in-memory parts instead of relying on this singleton.
 */
import type { SupabaseClient } from "@supabase/supabase-js";
import { db } from "../../db.js";
import { logger } from "../../logger.js";
import { loadAuthConfig, type AuthConfig } from "./config.js";
import {
  SupabaseAuthBackend,
  InMemoryAuthBackend,
  type AuthBackend,
} from "./backend.js";
import {
  SupabaseProfileStore,
  InMemoryProfileStore,
  type ProfileStore,
} from "./profile-store.js";
import {
  SupabasePasskeyStore,
  InMemoryPasskeyStore,
  type PasskeyStore,
} from "./passkey-store.js";
import { PasskeyService } from "./passkey.js";
import { AuthService } from "./service.js";

export interface AuthRuntime {
  config: AuthConfig;
  backend: AuthBackend;
  profiles: ProfileStore;
  passkeys: PasskeyStore;
  passkeyService: PasskeyService;
  authService: AuthService;
}

/** Build a runtime from explicit parts (used by tests and the singleton). */
export function createAuthRuntime(
  config: AuthConfig,
  backend: AuthBackend,
  profiles: ProfileStore,
  passkeys: PasskeyStore,
): AuthRuntime {
  const passkeyService = new PasskeyService(config, passkeys);
  const authService = new AuthService(config, backend, profiles);
  return { config, backend, profiles, passkeys, passkeyService, authService };
}

let singleton: AuthRuntime | null = null;

/** Lazily construct (and cache) the production/dev runtime from config + db(). */
export function getAuthRuntime(): AuthRuntime {
  if (singleton) return singleton;
  const config = loadAuthConfig();

  if (config.backend === "memory") {
    logger().warn("auth: using the in-memory DEVELOPMENT backend (no Supabase)", {
      backend: "memory",
    });
    singleton = createAuthRuntime(
      config,
      new InMemoryAuthBackend(),
      new InMemoryProfileStore(),
      new InMemoryPasskeyStore(),
    );
    return singleton;
  }

  const client: SupabaseClient = db();
  singleton = createAuthRuntime(
    config,
    new SupabaseAuthBackend(client),
    new SupabaseProfileStore(client),
    new SupabasePasskeyStore(client),
  );
  return singleton;
}

/** Test seam: reset the cached singleton. */
export function resetAuthRuntime(): void {
  singleton = null;
}
