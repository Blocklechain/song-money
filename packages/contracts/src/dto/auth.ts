/**
 * Auth DTOs (SPEC §14). One account = player + artist capabilities. Supabase
 * Auth issues the session; the API wraps signup to also create the profile row
 * and grant signup tokens (SPEC §10). Passwords never leave the client in any
 * response.
 */
import { z } from "zod";
import { Email, Password, Username, Uuid, IsoTimestamp } from "../common.js";

/**
 * POST /auth/signup.
 *
 * `accept_terms` is the App-Store / legal gate (SPEC §15): account creation
 * requires the user to accept the CURRENT Terms of Service + Privacy Policy. It
 * is optional in the schema for backward compatibility, but the server REJECTS a
 * signup unless it is `true` (see services/api/src/modules/auth/routes.ts) and
 * records acceptance of whatever versions are current at signup time — the
 * client never chooses the version.
 */
export const SignupRequest = z.object({
  username: Username,
  email: Email,
  password: Password,
  accept_terms: z.boolean().optional(),
});
export type SignupRequest = z.infer<typeof SignupRequest>;

/** POST /auth/signin — accepts username OR email. */
export const SigninRequest = z.object({
  identifier: z.union([Username, Email]),
  password: Password,
});
export type SigninRequest = z.infer<typeof SigninRequest>;

/** Opaque session returned to clients (mirrors Supabase session shape). */
export const AuthSession = z.object({
  access_token: z.string(),
  refresh_token: z.string(),
  token_type: z.literal("bearer"),
  expires_at: z.number().int(),
});
export type AuthSession = z.infer<typeof AuthSession>;

/** The authenticated user as the API exposes it. */
export const AuthUser = z.object({
  user_id: Uuid,
  username: Username,
  email: Email,
  email_verified: z.boolean(),
  is_artist: z.boolean(),
  created_at: IsoTimestamp,
});
export type AuthUser = z.infer<typeof AuthUser>;

/** Response for signup and signin. */
export const AuthResponse = z.object({
  user: AuthUser,
  session: AuthSession,
});
export type AuthResponse = z.infer<typeof AuthResponse>;

/** GET /auth/me */
export const MeResponse = z.object({
  user: AuthUser,
});
export type MeResponse = z.infer<typeof MeResponse>;

/** POST /auth/signout */
export const SignoutResponse = z.object({
  signed_out: z.literal(true),
});
export type SignoutResponse = z.infer<typeof SignoutResponse>;
