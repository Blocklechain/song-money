/** Shared test fixtures: a memory-backed auth config + runtime (no Supabase). */
import type { AuthConfig } from "../config.js";
import { InMemoryAuthBackend } from "../backend.js";
import { InMemoryProfileStore } from "../profile-store.js";
import { InMemoryPasskeyStore } from "../passkey-store.js";
import { createAuthRuntime, type AuthRuntime } from "../runtime.js";

export const TEST_ORIGIN = "http://localhost:3000";

export function testConfig(overrides: Partial<AuthConfig> = {}): AuthConfig {
  return {
    backend: "memory",
    isProduction: false,
    signupGrants: true,
    requireEmailVerification: false,
    webauthn: {
      rpID: "localhost",
      rpName: "song.money Rhythm (test)",
      origins: [TEST_ORIGIN],
      challengeTtlSeconds: 300,
    },
    ...overrides,
  };
}

export function memoryRuntime(config: AuthConfig = testConfig()): AuthRuntime {
  return createAuthRuntime(
    config,
    new InMemoryAuthBackend(),
    new InMemoryProfileStore(),
    new InMemoryPasskeyStore(),
  );
}
