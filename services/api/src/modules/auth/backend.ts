/**
 * Auth backend abstraction (SPEC §14). Wraps the credential/session authority so
 * the module's business logic is testable and so a labeled development adapter
 * can stand in when Supabase is unavailable locally.
 *
 *  - `SupabaseAuthBackend` — production. Supabase Auth (GoTrue) owns passwords,
 *    sessions, email verification and recovery. Driven through the service-role
 *    client's admin + token APIs.
 *  - `InMemoryAuthBackend` — DEVELOPMENT ADAPTER (never in production; guarded by
 *    config). A self-contained, deterministic credential store used by the test
 *    suite and for offline module development. It faithfully reproduces the
 *    observable behaviour the production backend must have (duplicate-email
 *    rejection, wrong-password rejection, opaque bearer sessions) rather than
 *    silently short-circuiting it.
 */
import { randomUUID, randomBytes, scryptSync, timingSafeEqual } from "node:crypto";
import type { SupabaseClient } from "@supabase/supabase-js";
import { AppError } from "@songmoney/shared";
import type { AuthSession } from "@songmoney/contracts";

/** A backend user record (credential-authority view; no profile data). */
export interface BackendUser {
  userId: string;
  email: string;
  emailVerified: boolean;
}

export interface CreateUserInput {
  email: string;
  password: string;
  username: string;
  /** When true the email is marked confirmed immediately (no verification). */
  autoConfirm: boolean;
}

export interface SignInResult {
  session: AuthSession;
  user: BackendUser;
}

/** The credential/session authority behind the auth module. */
export interface AuthBackend {
  readonly kind: "supabase" | "memory";
  createUser(input: CreateUserInput): Promise<BackendUser>;
  deleteUser(userId: string): Promise<void>;
  getUserById(userId: string): Promise<BackendUser | null>;
  findUserByEmail(email: string): Promise<BackendUser | null>;
  signInWithPassword(email: string, password: string): Promise<SignInResult>;
  /** Revoke the session behind a bearer access token (best-effort). */
  signOut(accessToken: string): Promise<void>;
  /** Mint a fresh session for an already-authenticated user (passkey login). */
  issueSessionForUser(userId: string): Promise<AuthSession>;
  /** Produce a password-recovery link, or null if the account does not exist. */
  generateRecoveryLink(email: string): Promise<string | null>;
  /** Produce an email-verification link, or null if nothing to verify. */
  generateVerificationLink(email: string): Promise<string | null>;
}

// =============================================================================
// Supabase backend (production)
// =============================================================================

export class SupabaseAuthBackend implements AuthBackend {
  readonly kind = "supabase" as const;
  constructor(private readonly client: SupabaseClient) {}

  async createUser(input: CreateUserInput): Promise<BackendUser> {
    const { data, error } = await this.client.auth.admin.createUser({
      email: input.email,
      password: input.password,
      email_confirm: input.autoConfirm,
      user_metadata: { username: input.username },
    });
    if (error || !data.user) {
      // GoTrue returns 422 for an already-registered email.
      if (error && /already|exists|registered/i.test(error.message)) {
        throw AppError.conflict("An account with this email already exists");
      }
      throw AppError.internal(`createUser failed: ${error?.message ?? "unknown"}`);
    }
    return toBackendUser(data.user);
  }

  async deleteUser(userId: string): Promise<void> {
    const { error } = await this.client.auth.admin.deleteUser(userId);
    if (error) throw AppError.internal(`deleteUser failed: ${error.message}`);
  }

  async getUserById(userId: string): Promise<BackendUser | null> {
    const { data, error } = await this.client.auth.admin.getUserById(userId);
    if (error || !data.user) return null;
    return toBackendUser(data.user);
  }

  async findUserByEmail(email: string): Promise<BackendUser | null> {
    // auth-js lacks a direct get-by-email; page through the admin listing.
    // Kept small for Phase 1 scale; replace with an indexed lookup at volume.
    const target = email.toLowerCase();
    for (let page = 1; page <= 50; page++) {
      const { data, error } = await this.client.auth.admin.listUsers({ page, perPage: 200 });
      if (error) throw AppError.internal(`findUserByEmail failed: ${error.message}`);
      const hit = data.users.find((u) => (u.email ?? "").toLowerCase() === target);
      if (hit) return toBackendUser(hit);
      if (data.users.length < 200) break;
    }
    return null;
  }

  async signInWithPassword(email: string, password: string): Promise<SignInResult> {
    const { data, error } = await this.client.auth.signInWithPassword({ email, password });
    if (error || !data.session || !data.user) {
      throw AppError.unauthorized("Invalid credentials");
    }
    return { session: toSession(data.session), user: toBackendUser(data.user) };
  }

  async signOut(accessToken: string): Promise<void> {
    // Revoke the single session tied to this token. Failures are non-fatal.
    try {
      await this.client.auth.admin.signOut(accessToken, "local");
    } catch {
      /* best-effort */
    }
  }

  async issueSessionForUser(userId: string): Promise<AuthSession> {
    // Passkey login: the assertion is already verified, so mint a real GoTrue
    // session via the admin magiclink → verifyOtp exchange (no password). This
    // requires email auth to be enabled on the Supabase project.
    const user = await this.getUserById(userId);
    if (!user) throw AppError.notFound("User not found");
    const { data, error } = await this.client.auth.admin.generateLink({
      type: "magiclink",
      email: user.email,
    });
    if (error || !data.properties?.hashed_token) {
      throw AppError.internal(`session mint failed: ${error?.message ?? "no token"}`);
    }
    const verified = await this.client.auth.verifyOtp({
      type: "magiclink",
      token_hash: data.properties.hashed_token,
    });
    if (verified.error || !verified.data.session) {
      throw AppError.internal(`session mint verify failed: ${verified.error?.message ?? "no session"}`);
    }
    return toSession(verified.data.session);
  }

  async generateRecoveryLink(email: string): Promise<string | null> {
    const { data, error } = await this.client.auth.admin.generateLink({ type: "recovery", email });
    if (error) return null;
    return data.properties?.action_link ?? null;
  }

  async generateVerificationLink(email: string): Promise<string | null> {
    // `magiclink` produces a confirm-and-sign-in link for an existing account
    // without needing the password (unlike the `signup` link type), which is
    // what an email-verification resend requires.
    const { data, error } = await this.client.auth.admin.generateLink({ type: "magiclink", email });
    if (error) return null;
    return data.properties?.action_link ?? null;
  }
}

function toBackendUser(u: { id: string; email?: string | null; email_confirmed_at?: string | null }): BackendUser {
  return {
    userId: u.id,
    email: u.email ?? "",
    emailVerified: Boolean(u.email_confirmed_at),
  };
}

function toSession(s: {
  access_token: string;
  refresh_token: string;
  expires_at?: number;
}): AuthSession {
  return {
    access_token: s.access_token,
    refresh_token: s.refresh_token,
    token_type: "bearer",
    expires_at: s.expires_at ?? Math.floor(Date.now() / 1000) + 3600,
  };
}

// =============================================================================
// In-memory backend (DEVELOPMENT ADAPTER — never production)
// =============================================================================

interface MemUser {
  userId: string;
  email: string;
  passwordHash: Buffer;
  salt: Buffer;
  emailVerified: boolean;
}

export class InMemoryAuthBackend implements AuthBackend {
  readonly kind = "memory" as const;
  private readonly byId = new Map<string, MemUser>();
  private readonly byEmail = new Map<string, string>();
  /** access_token -> userId, so the shared bearer path can resolve dev tokens. */
  private readonly sessions = new Map<string, string>();

  async createUser(input: CreateUserInput): Promise<BackendUser> {
    const key = input.email.toLowerCase();
    if (this.byEmail.has(key)) {
      throw AppError.conflict("An account with this email already exists");
    }
    const salt = randomBytes(16);
    const user: MemUser = {
      userId: randomUUID(),
      email: input.email,
      salt,
      passwordHash: scryptSync(input.password, salt, 32),
      emailVerified: input.autoConfirm,
    };
    this.byId.set(user.userId, user);
    this.byEmail.set(key, user.userId);
    return this.view(user);
  }

  async deleteUser(userId: string): Promise<void> {
    const user = this.byId.get(userId);
    if (!user) return;
    this.byId.delete(userId);
    this.byEmail.delete(user.email.toLowerCase());
    for (const [token, uid] of this.sessions) if (uid === userId) this.sessions.delete(token);
  }

  async getUserById(userId: string): Promise<BackendUser | null> {
    const u = this.byId.get(userId);
    return u ? this.view(u) : null;
  }

  async findUserByEmail(email: string): Promise<BackendUser | null> {
    const id = this.byEmail.get(email.toLowerCase());
    const u = id ? this.byId.get(id) : undefined;
    return u ? this.view(u) : null;
  }

  async signInWithPassword(email: string, password: string): Promise<SignInResult> {
    const id = this.byEmail.get(email.toLowerCase());
    const user = id ? this.byId.get(id) : undefined;
    if (!user) throw AppError.unauthorized("Invalid credentials");
    const candidate = scryptSync(password, user.salt, 32);
    if (candidate.length !== user.passwordHash.length || !timingSafeEqual(candidate, user.passwordHash)) {
      throw AppError.unauthorized("Invalid credentials");
    }
    return { session: this.mint(user.userId), user: this.view(user) };
  }

  async signOut(accessToken: string): Promise<void> {
    this.sessions.delete(accessToken);
  }

  async issueSessionForUser(userId: string): Promise<AuthSession> {
    if (!this.byId.has(userId)) throw AppError.notFound("User not found");
    return this.mint(userId);
  }

  async generateRecoveryLink(email: string): Promise<string | null> {
    const id = this.byEmail.get(email.toLowerCase());
    if (!id) return null;
    return `https://dev.invalid/auth/recover?token=${randomUUID()}`;
  }

  async generateVerificationLink(email: string): Promise<string | null> {
    const id = this.byEmail.get(email.toLowerCase());
    if (!id) return null;
    return `https://dev.invalid/auth/verify?token=${randomUUID()}`;
  }

  /** Dev-only: resolve a bearer token minted by this backend to a user. */
  resolveToken(accessToken: string): BackendUser | null {
    const id = this.sessions.get(accessToken);
    const u = id ? this.byId.get(id) : undefined;
    return u ? this.view(u) : null;
  }

  private mint(userId: string): AuthSession {
    const access = `dev.${randomBytes(24).toString("base64url")}`;
    this.sessions.set(access, userId);
    return {
      access_token: access,
      refresh_token: `dev.${randomBytes(24).toString("base64url")}`,
      token_type: "bearer",
      expires_at: Math.floor(Date.now() / 1000) + 3600,
    };
  }

  private view(u: MemUser): BackendUser {
    return { userId: u.userId, email: u.email, emailVerified: u.emailVerified };
  }
}
