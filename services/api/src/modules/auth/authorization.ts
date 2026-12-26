/**
 * Authorization helpers that OTHER API modules reuse (SPEC §14, §16).
 *
 * Builds on the shared `requireAuth` (which validates the Supabase bearer token
 * and attaches the principal). These helpers add application-level
 * authorization: loading the caller's profile, asserting artist capability, and
 * asserting the caller owns the targeted account. The service-role DB client
 * bypasses RLS, so modules MUST assert ownership here rather than assume it.
 *
 * Example (another module):
 *   import { requireAuth } from "../../auth-middleware.js";
 *   import { requireArtist, getProfile } from "../auth/authorization.js";
 *   routes.post("/", requireAuth, requireArtist, async (c) => {
 *     const profile = getProfile(c); // guaranteed artist
 *   });
 */
import type { Context, MiddlewareHandler } from "hono";
import { AppError } from "@songmoney/shared";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth } from "../../auth-middleware.js";
import { getAuthRuntime } from "./runtime.js";
import type { ProfileRecord } from "./profile-store.js";

/** Per-request profile cache (keyed by the Hono context object). */
const profileCache = new WeakMap<Context, ProfileRecord>();

/**
 * Load (and cache) the authenticated caller's profile. Must run after
 * `requireAuth`. Throws 404 if the token is valid but no profile row exists
 * (e.g. an auth user whose account creation did not complete).
 */
export async function loadProfile(c: Context<AppEnv>): Promise<ProfileRecord> {
  const cached = profileCache.get(c);
  if (cached) return cached;
  const auth = getAuth(c);
  const profile = await getAuthRuntime().profiles.getProfile(auth.userId);
  if (!profile) throw AppError.notFound("Profile not found for authenticated user");
  profileCache.set(c, profile);
  return profile;
}

/**
 * Synchronous accessor for a profile already loaded by `loadProfile` or the
 * `requireArtist` / `attachProfile` middleware. Throws if not yet loaded.
 */
export function getProfile(c: Context<AppEnv>): ProfileRecord {
  const cached = profileCache.get(c);
  if (!cached) throw AppError.internal("Profile not loaded — run loadProfile/requireArtist first");
  return cached;
}

/** Middleware: load the caller's profile and cache it (after `requireAuth`). */
export const attachProfile: MiddlewareHandler<AppEnv> = async (c, next) => {
  await loadProfile(c);
  await next();
};

/** Middleware: require the caller to have artist capability (SPEC §14). */
export const requireArtist: MiddlewareHandler<AppEnv> = async (c, next) => {
  const profile = await loadProfile(c);
  if (!profile.isArtist) {
    throw AppError.forbidden("This action requires an artist profile");
  }
  await next();
};

/**
 * Assert the authenticated caller is `targetUserId` (ownership of an account
 * resource). Reusable by any module operating on `/:userId/...` paths.
 */
export function requireSelf(c: Context<AppEnv>, targetUserId: string): void {
  const auth = getAuth(c);
  if (auth.userId !== targetUserId) {
    throw AppError.forbidden("You may only act on your own account");
  }
}

/**
 * Middleware factory: assert the caller owns the account identified by a route
 * param (default `userId`). Usage: `routes.get("/:userId", requireAuth, requireSelfParam())`.
 */
export function requireSelfParam(param = "userId"): MiddlewareHandler<AppEnv> {
  return async (c, next) => {
    requireSelf(c, c.req.param(param) ?? "");
    await next();
  };
}
