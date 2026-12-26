/**
 * Auth middleware (SPEC §14, §16). Validates a Supabase-issued bearer token and
 * attaches the authenticated principal to the request context. Modules read
 * `c.get("auth")`. `requireAuth` rejects unauthenticated requests;
 * `optionalAuth` attaches the principal when present but never rejects.
 */
import { createMiddleware } from "hono/factory";
import { AppError } from "@songmoney/shared";
import { db } from "./db.js";

/** The authenticated principal attached to the request context. */
export interface AuthPrincipal {
  userId: string;
  email: string | undefined;
}

/** Hono environment shared by every module router. */
export interface AppEnv {
  Variables: {
    auth?: AuthPrincipal;
  };
}

function bearer(header: string | undefined): string | null {
  if (!header) return null;
  const match = /^Bearer\s+(.+)$/i.exec(header.trim());
  return match ? match[1]!.trim() : null;
}

async function resolvePrincipal(token: string): Promise<AuthPrincipal | null> {
  const { data, error } = await db().auth.getUser(token);
  if (error || !data.user) return null;
  return { userId: data.user.id, email: data.user.email ?? undefined };
}

/** Rejects with 401 unless a valid bearer token is present. */
export const requireAuth = createMiddleware<AppEnv>(async (c, next) => {
  const token = bearer(c.req.header("authorization"));
  if (!token) throw AppError.unauthorized("Missing bearer token");
  const principal = await resolvePrincipal(token);
  if (!principal) throw AppError.unauthorized("Invalid or expired token");
  c.set("auth", principal);
  await next();
});

/** Attaches the principal when a valid token is present; never rejects. */
export const optionalAuth = createMiddleware<AppEnv>(async (c, next) => {
  const token = bearer(c.req.header("authorization"));
  if (token) {
    const principal = await resolvePrincipal(token);
    if (principal) c.set("auth", principal);
  }
  await next();
});

/** Convenience accessor used inside module handlers after `requireAuth`. */
export function getAuth(c: { get: (k: "auth") => AuthPrincipal | undefined }): AuthPrincipal {
  const auth = c.get("auth");
  if (!auth) throw AppError.unauthorized();
  return auth;
}
