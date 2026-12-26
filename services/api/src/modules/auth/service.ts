/**
 * Auth orchestration (SPEC §14, §10). Coordinates the credential backend
 * (Supabase Auth) with the application profile + token-grant store, with
 * compensating cleanup so a failed signup never leaves an orphaned auth user or
 * a half-created account, and so username uniqueness is enforced by the DB.
 */
import { AppError } from "@songmoney/shared";
import type { AuthResponse, AuthUser, SigninRequest, SignupRequest } from "@songmoney/contracts";
import { logger } from "../../logger.js";
import type { AuthConfig } from "./config.js";
import type { AuthBackend, BackendUser } from "./backend.js";
import type { ProfileRecord, ProfileStore } from "./profile-store.js";

export class AuthService {
  constructor(
    private readonly config: AuthConfig,
    private readonly backend: AuthBackend,
    private readonly profiles: ProfileStore,
  ) {}

  /**
   * Create an account (one identity, player + artist capabilities). Order:
   * create credential user → create profile (DB enforces case-insensitive
   * username uniqueness) → grant free signup tokens (idempotent) → issue a
   * session. Each later failure compensates the earlier steps.
   */
  async signup(req: SignupRequest): Promise<AuthResponse> {
    const autoConfirm = !this.config.requireEmailVerification;

    const backendUser = await this.backend.createUser({
      email: req.email,
      password: req.password,
      username: req.username,
      autoConfirm,
    });

    let profile: ProfileRecord;
    try {
      profile = await this.profiles.createProfile(backendUser.userId, req.username);
    } catch (e) {
      await this.compensate(backendUser.userId, "profile-create");
      throw e; // conflict (username taken) or internal — surfaced as-is
    }

    if (this.config.signupGrants) {
      try {
        await this.profiles.grantSignupTokens(backendUser.userId);
      } catch (e) {
        await this.compensate(backendUser.userId, "signup-grant");
        throw AppError.internal(`Signup failed while granting tokens: ${(e as Error).message}`);
      }
    }

    const { session } = await this.backend.signInWithPassword(req.email, req.password);
    logger().info("auth: account created", { userId: backendUser.userId });
    return { user: buildAuthUser(profile, backendUser), session };
  }

  /** Sign in with username OR email + password (SPEC §14). */
  async signin(req: SigninRequest): Promise<AuthResponse> {
    const email = await this.resolveEmail(req.identifier);
    if (!email) throw AppError.unauthorized("Invalid credentials");

    const { session, user } = await this.backend.signInWithPassword(email, req.password);
    const profile = await this.profiles.getProfile(user.userId);
    if (!profile) throw AppError.internal("Authenticated user has no profile");
    return { user: buildAuthUser(profile, user), session };
  }

  async signout(accessToken: string): Promise<void> {
    await this.backend.signOut(accessToken);
  }

  /** Issue a fresh session for an already-authenticated user (passkey login). */
  async loginWithUserId(userId: string): Promise<AuthResponse> {
    const profile = await this.profiles.getProfile(userId);
    const backendUser = await this.backend.getUserById(userId);
    if (!profile || !backendUser) throw AppError.notFound("Account not found");
    const session = await this.backend.issueSessionForUser(userId);
    return { user: buildAuthUser(profile, backendUser), session };
  }

  async me(userId: string): Promise<AuthUser> {
    const profile = await this.profiles.getProfile(userId);
    const backendUser = await this.backend.getUserById(userId);
    if (!profile || !backendUser) throw AppError.notFound("Account not found");
    return buildAuthUser(profile, backendUser);
  }

  /**
   * Begin password recovery. Always returns ok (no account enumeration). The
   * dev action link is returned only by the development adapter.
   */
  async requestPasswordRecovery(email: string): Promise<string | null> {
    const link = await this.backend.generateRecoveryLink(email).catch(() => null);
    return this.config.backend === "memory" ? link : null;
  }

  async resendEmailVerification(email: string): Promise<string | null> {
    const link = await this.backend.generateVerificationLink(email).catch(() => null);
    return this.config.backend === "memory" ? link : null;
  }

  /** Permanently delete the account (SPEC §14). Requires username confirmation. */
  async deleteAccount(userId: string, confirmUsername: string): Promise<string> {
    const profile = await this.profiles.getProfile(userId);
    if (!profile) throw AppError.notFound("Account not found");
    if (profile.usernameDisplay.toLowerCase() !== confirmUsername.toLowerCase()) {
      throw AppError.badRequest("Username confirmation does not match");
    }
    // Deleting the auth user cascades the profile (FK on delete cascade); the
    // explicit profile delete covers adapters without that cascade.
    await this.backend.deleteUser(userId);
    await this.profiles.deleteProfile(userId).catch(() => undefined);
    logger().info("auth: account deleted", { userId });
    return userId;
  }

  private async resolveEmail(identifier: string): Promise<string | null> {
    if (identifier.includes("@")) return identifier;
    const profile = await this.profiles.getProfileByUsername(identifier);
    if (!profile) return null;
    const backendUser = await this.backend.getUserById(profile.userId);
    return backendUser?.email ?? null;
  }

  private async compensate(userId: string, stage: string): Promise<void> {
    try {
      await this.profiles.deleteProfile(userId).catch(() => undefined);
      await this.backend.deleteUser(userId);
    } catch (e) {
      // Log and continue: the caller's original error is the meaningful one.
      logger().error("auth: signup compensation failed", { userId, stage, error: e });
    }
  }
}

function buildAuthUser(profile: ProfileRecord, backendUser: BackendUser): AuthUser {
  return {
    user_id: profile.userId,
    username: profile.usernameDisplay,
    email: backendUser.email,
    email_verified: backendUser.emailVerified,
    is_artist: profile.isArtist,
    created_at: profile.createdAt,
  };
}
