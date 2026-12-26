/**
 * Admin authorization gate (SPEC §15 — protected admin tooling; §14 role-based
 * access). The protected backend is reachable by two trusted principals:
 *
 *   1. A human admin: an authenticated Supabase user whose `app_metadata.is_admin`
 *      claim is true. This mirrors the DB's `public.is_admin()` RLS helper
 *      (0001_init.sql) so the API gate and the database backstop agree on who an
 *      admin is — no admin column is invented on `profiles`.
 *   2. (bootstrap) A user id present in the `ADMIN_USER_IDS` env allowlist — a
 *      config-driven way to grant the first admins before an app_metadata claim
 *      is set. Clearly env-gated; empty by default (fail-closed).
 *
 * Interface-first (`AdminAuthorizer`) so route guards are unit-tested with a
 * fake authorizer and no Supabase (SPEC §23 "admin-only enforcement").
 */
import { createMiddleware } from "hono/factory";
import { timingSafeEqual } from "node:crypto";
import { AppError } from "@songmoney/shared";
import { optionalStr, list } from "@songmoney/shared";
import type { AppEnv } from "../../auth-middleware.js";
import { requireAuth, getAuth } from "../../auth-middleware.js";
import { db } from "../../db.js";
import { logger } from "../../logger.js";

/** Decides whether a given authenticated user id has admin privileges. */
export interface AdminAuthorizer {
  isAdmin(userId: string): Promise<boolean>;
}

/** The env allowlist of bootstrap admin user ids (empty by default). */
function allowlist(): string[] {
  return list("ADMIN_USER_IDS", [], process.env);
}

/**
 * Supabase-backed authorizer used at runtime. Checks the env allowlist first
 * (cheap, no network), then the user's `app_metadata.is_admin` claim via the
 * service-role Admin API.
 */
export function supabaseAdminAuthorizer(): AdminAuthorizer {
  return {
    async isAdmin(userId) {
      if (allowlist().includes(userId)) return true;
      const { data, error } = await db().auth.admin.getUserById(userId);
      if (error || !data.user) {
        logger().warn("admin authz: could not load user", { userId, error: error?.message });
        return false;
      }
      const meta = data.user.app_metadata as Record<string, unknown> | undefined;
      return meta?.["is_admin"] === true || meta?.["is_admin"] === "true";
    },
  };
}

/**
 * Enforcement decision, independent of transport/auth resolution: throw 403
 * unless the principal already attached to the context is an admin. Assumes a
 * principal is present (throws 401 via `getAuth` otherwise). Exposed separately
 * so the admin-only enforcement is unit-tested without a live Supabase session.
 */
export function requireAdminPrincipal(authorizer: AdminAuthorizer) {
  return createMiddleware<AppEnv>(async (c, next) => {
    const auth = getAuth(c); // 401 if no principal was attached
    const ok = await authorizer.isAdmin(auth.userId);
    if (!ok) {
      logger().warn("admin authz denied", { userId: auth.userId, path: c.req.path });
      throw AppError.forbidden("Admin privileges required");
    }
    await next();
  });
}

/**
 * Middleware factory: require an authenticated admin. Runs `requireAuth` first
 * (resolves + attaches the Supabase principal), then the admin enforcement
 * decision. Returns 401 when unauthenticated, 403 when authenticated but not an
 * admin.
 */
export function requireAdmin(authorizer: AdminAuthorizer) {
  const decide = requireAdminPrincipal(authorizer);
  return createMiddleware<AppEnv>(async (c, next) => {
    await requireAuth(c, async () => {
      await decide(c, next);
    });
  });
}

/** Constant-time string comparison for the internal service key. */
export function safeKeyEqual(a: string, b: string): boolean {
  const ab = Buffer.from(a);
  const bb = Buffer.from(b);
  if (ab.length !== bb.length) return false;
  return timingSafeEqual(ab, bb);
}

/**
 * Middleware factory for TRUSTED internal callers OR admins. Allows the request
 * when the `X-Internal-Key` header matches `INTERNAL_API_KEY` (the chart-worker
 * pipeline calling the moderation-eligibility gate), otherwise falls back to the
 * admin gate. Fail-closed: if `INTERNAL_API_KEY` is unset, only admins pass.
 */
export function requireInternalOrAdmin(authorizer: AdminAuthorizer) {
  const adminGate = requireAdmin(authorizer);
  return createMiddleware<AppEnv>(async (c, next) => {
    const configured = optionalStr("INTERNAL_API_KEY", process.env);
    const provided = c.req.header("x-internal-key");
    if (configured && provided && safeKeyEqual(provided, configured)) {
      await next();
      return;
    }
    await adminGate(c, next);
  });
}
