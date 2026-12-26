/**
 * Auth module routes (SPEC §14). Mounted at `/auth` by the folder auto-loader.
 *
 *   POST   /auth/signup
 *   POST   /auth/signin
 *   POST   /auth/signout                       (bearer)
 *   GET    /auth/me                            (bearer)
 *   DELETE /auth/me                            410 GONE — use POST /account/deletion
 *   POST   /auth/recover                       password recovery (scaffolding)
 *   POST   /auth/verify-email/resend           email verification (scaffolding)
 *   POST   /auth/passkeys/register/options     (bearer)  WebAuthn
 *   POST   /auth/passkeys/register/verify      (bearer)
 *   GET    /auth/passkeys                       (bearer)
 *   DELETE /auth/passkeys/:credentialId         (bearer)
 *   POST   /auth/passkeys/authenticate/options
 *   POST   /auth/passkeys/authenticate/verify   → session (passkey login)
 */
import { Hono } from "hono";
import {
  SignupRequest,
  SigninRequest,
  type ApiErrorResponse,
  type AuthResponse,
  type MeResponse,
  type SignoutResponse,
} from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { requireAuth, getAuth } from "../../auth-middleware.js";
import { validateBody } from "../../validate.js";
import { getAuthRuntime } from "./runtime.js";
import { loadProfile } from "./authorization.js";
import { assertSignupAcceptsTerms } from "./terms-gate.js";
import { supabaseAccountStore } from "../account/store.js";
import { acceptCurrentPolicies } from "../account/service.js";
import { rateLimitMiddleware, abuseRateLimits, clientIp } from "../sessions/rate-limit.js";

// Abuse coverage (SPEC §19): signup and the login surfaces (password signin +
// passkey authenticate) are brute-force / costly-WebAuthn targets, keyed by
// client IP (callers are unauthenticated here). Durable Postgres limiter.
const signupLimit = rateLimitMiddleware({
  surface: "auth_signup",
  rule: abuseRateLimits().auth_signup,
  key: clientIp,
});
const loginLimit = rateLimitMiddleware({
  surface: "auth_login",
  rule: abuseRateLimits().auth_login,
  key: clientIp,
});
import {
  PasswordRecoveryRequest,
  ResendVerificationRequest,
  PasskeyRegistrationVerifyRequest,
  PasskeyAuthenticationOptionsRequest,
  PasskeyAuthenticationVerifyRequest,
  type AuthActionAck,
  type PasskeyRegistrationVerifyResponse,
  type PasskeyListResponse,
} from "./dto.js";

const routes = new Hono<AppEnv>();

function bearerToken(c: { req: { header: (k: string) => string | undefined } }): string {
  const h = c.req.header("authorization") ?? "";
  return h.replace(/^Bearer\s+/i, "").trim();
}

// --- Account ----------------------------------------------------------------

routes.post("/signup", signupLimit, async (c) => {
  const body = await validateBody(c, SignupRequest);
  // Terms gate (SPEC §15, App Store §15): block account creation unless the user
  // accepts the current Terms + Privacy versions. Server-authoritative — checked
  // BEFORE any account is created so a rejected signup leaves no orphan.
  assertSignupAcceptsTerms(body);
  const out: AuthResponse = await getAuthRuntime().authService.signup(body);
  // Record acceptance of the CURRENT published policy versions for the new
  // account (the server chooses the versions). This immediately satisfies the
  // upload terms gate; a later version bump re-opens the gate (SPEC §15).
  await acceptCurrentPolicies(supabaseAccountStore(), out.user.user_id);
  return c.json(out, 201);
});

routes.post("/signin", loginLimit, async (c) => {
  const body = await validateBody(c, SigninRequest);
  const out: AuthResponse = await getAuthRuntime().authService.signin(body);
  return c.json(out, 200);
});

routes.post("/signout", requireAuth, async (c) => {
  await getAuthRuntime().authService.signout(bearerToken(c));
  const out: SignoutResponse = { signed_out: true };
  return c.json(out, 200);
});

routes.get("/me", requireAuth, async (c) => {
  const auth = getAuth(c);
  const user = await getAuthRuntime().authService.me(auth.userId);
  const out: MeResponse = { user };
  return c.json(out, 200);
});

/**
 * DELETE /auth/me — RETIRED (410 Gone). The legacy hard-delete conflicted with
 * the Phase-7 grace-period anonymize-in-place model: a real account always has
 * free-grant rows in the append-only `token_transactions` ledger, whose
 * `ON DELETE CASCADE` + `prevent_mutation` trigger make a row drop error out.
 * `POST /account/deletion` (grace period → `purge_account` tombstone) is now the
 * SINGLE deletion path (SPEC §14). We respond 410 with a pointer rather than
 * silently 404 so any stale caller gets a clear migration signal.
 */
routes.delete("/me", (c) => {
  const body: ApiErrorResponse = {
    error: {
      code: "not_found",
      message:
        "DELETE /auth/me has been retired. Use POST /account/deletion to request account deletion.",
      details: { use: "POST /account/deletion" },
    },
  };
  return c.json(body, 410);
});

// --- Recovery / verification (scaffolding) ----------------------------------

routes.post("/recover", async (c) => {
  const body = await validateBody(c, PasswordRecoveryRequest);
  const link = await getAuthRuntime().authService.requestPasswordRecovery(body.email);
  const out: AuthActionAck = { ok: true, dev_action_link: link };
  return c.json(out, 200);
});

routes.post("/verify-email/resend", async (c) => {
  const body = await validateBody(c, ResendVerificationRequest);
  const link = await getAuthRuntime().authService.resendEmailVerification(body.email);
  const out: AuthActionAck = { ok: true, dev_action_link: link };
  return c.json(out, 200);
});

// --- Passkeys (WebAuthn) ----------------------------------------------------

routes.post("/passkeys/register/options", requireAuth, async (c) => {
  const profile = await loadProfile(c);
  const options = await getAuthRuntime().passkeyService.registrationOptions({
    userId: profile.userId,
    name: profile.usernameDisplay,
    displayName: profile.usernameDisplay,
  });
  return c.json(options, 200);
});

routes.post("/passkeys/register/verify", requireAuth, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, PasskeyRegistrationVerifyRequest);
  const passkey = await getAuthRuntime().passkeyService.verifyRegistration(
    auth.userId,
    body.ceremony_id,
    body.response,
    body.label,
  );
  const out: PasskeyRegistrationVerifyResponse = { verified: true, passkey };
  return c.json(out, 201);
});

routes.get("/passkeys", requireAuth, async (c) => {
  const auth = getAuth(c);
  const passkeys = await getAuthRuntime().passkeyService.list(auth.userId);
  const out: PasskeyListResponse = { passkeys };
  return c.json(out, 200);
});

routes.delete("/passkeys/:credentialId", requireAuth, async (c) => {
  const auth = getAuth(c);
  await getAuthRuntime().passkeyService.remove(auth.userId, c.req.param("credentialId"));
  return c.json({ deleted: true }, 200);
});

routes.post("/passkeys/authenticate/options", async (c) => {
  const body = await validateBody(c, PasskeyAuthenticationOptionsRequest);
  const rt = getAuthRuntime();
  let userId: string | null = null;
  if (body.identifier) {
    const profile = body.identifier.includes("@")
      ? null
      : await rt.profiles.getProfileByUsername(body.identifier);
    // For email identifiers we leave userId null (discoverable login); a
    // username resolves to its account's allowCredentials.
    userId = profile?.userId ?? null;
  }
  const options = await rt.passkeyService.authenticationOptions(userId);
  return c.json(options, 200);
});

routes.post("/passkeys/authenticate/verify", loginLimit, async (c) => {
  const body = await validateBody(c, PasskeyAuthenticationVerifyRequest);
  const rt = getAuthRuntime();
  const { userId } = await rt.passkeyService.verifyAuthentication(body.ceremony_id, body.response);
  const out: AuthResponse = await rt.authService.loginWithUserId(userId);
  return c.json(out, 200);
});

export default routes;
