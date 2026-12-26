/**
 * Auth-module configuration (SPEC §14, §17: env-based config).
 *
 * Read directly from `process.env` because the shared `src/env.ts` loader (which
 * this module may not modify) does not yet carry auth-specific keys. The keys
 * this module introduces are documented for `.env.example` in the module README
 * and in the delivery's root-level-needs list.
 *
 * Two backends are supported:
 *  - `supabase` (production): Supabase Auth owns credentials, sessions, email
 *    verification and recovery; Postgres owns profiles, token grants and passkey
 *    credentials.
 *  - `memory` (clearly-labeled DEVELOPMENT ADAPTER): a self-contained in-process
 *    store so the auth module builds, runs and is tested locally WITHOUT any
 *    production credentials. It is never a silent substitute — selection is
 *    explicit via `AUTH_BACKEND`, it logs that it is active, and it refuses to
 *    run when `NODE_ENV=production`.
 */
import { AppError } from "@songmoney/shared";

export type AuthBackendMode = "supabase" | "memory";

export interface AuthConfig {
  /** Which identity backend is active. */
  backend: AuthBackendMode;
  /** True in production — the memory adapter is forbidden here. */
  isProduction: boolean;
  /** Free signup grants (SPEC §10): applied once per account, idempotently. */
  signupGrants: boolean;
  /** Whether signup leaves the email unconfirmed and requires verification. */
  requireEmailVerification: boolean;
  /** WebAuthn relying-party configuration (SPEC §14 passkeys). */
  webauthn: {
    /** RP ID — the registrable domain, e.g. `song.money`. No scheme/port. */
    rpID: string;
    /** Human-visible RP name shown by the authenticator UI. */
    rpName: string;
    /** Allowed origin(s) the ceremony must have occurred on. */
    origins: string[];
    /** Challenge/ceremony time-to-live (seconds). */
    challengeTtlSeconds: number;
  };
}

function envStr(key: string, fallback: string): string {
  const v = process.env[key];
  return v === undefined || v === "" ? fallback : v;
}

function envBool(key: string, fallback: boolean): boolean {
  const v = process.env[key];
  if (v === undefined || v === "") return fallback;
  return ["1", "true", "yes", "on"].includes(v.toLowerCase());
}

function envInt(key: string, fallback: number): number {
  const v = process.env[key];
  if (v === undefined || v === "") return fallback;
  const n = Number.parseInt(v, 10);
  return Number.isFinite(n) ? n : fallback;
}

function envList(key: string, fallback: string[]): string[] {
  const v = process.env[key];
  if (v === undefined || v === "") return fallback;
  return v
    .split(",")
    .map((s) => s.trim())
    .filter((s) => s.length > 0);
}

/** Load and validate the auth-module configuration from the environment. */
export function loadAuthConfig(env: NodeJS.ProcessEnv = process.env): AuthConfig {
  const isProduction = (env.NODE_ENV ?? "development") === "production";

  const rawBackend = envStr("AUTH_BACKEND", "supabase").toLowerCase();
  if (rawBackend !== "supabase" && rawBackend !== "memory") {
    throw AppError.internal(`AUTH_BACKEND must be 'supabase' or 'memory', got '${rawBackend}'`);
  }
  if (rawBackend === "memory" && isProduction) {
    throw AppError.internal(
      "AUTH_BACKEND=memory is a development adapter and must never run with NODE_ENV=production",
    );
  }

  const origins = envList("AUTH_WEBAUTHN_ORIGINS", envList("API_CORS_ORIGINS", ["http://localhost:3000"]));

  return {
    backend: rawBackend,
    isProduction,
    signupGrants: envBool("AUTH_SIGNUP_GRANTS", true),
    requireEmailVerification: envBool("AUTH_REQUIRE_EMAIL_VERIFICATION", false),
    webauthn: {
      rpID: envStr("AUTH_WEBAUTHN_RP_ID", "localhost"),
      rpName: envStr("AUTH_WEBAUTHN_RP_NAME", "song.money Rhythm"),
      origins,
      challengeTtlSeconds: envInt("AUTH_WEBAUTHN_CHALLENGE_TTL_SECONDS", 300),
    },
  };
}
