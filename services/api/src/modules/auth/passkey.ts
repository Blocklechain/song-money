/**
 * Passkey (WebAuthn) ceremonies (SPEC §14) built on `@simplewebauthn/server` —
 * a maintained, production-ready library. No custom cryptography: option
 * generation, attestation verification, assertion verification and counter
 * checks are all performed by the library. This module only orchestrates the
 * ceremony lifecycle (challenge storage, credential persistence, replay-counter
 * advancement) and maps results to the API's DTOs.
 */
import { randomUUID } from "node:crypto";
import { AppError } from "@songmoney/shared";
import {
  generateRegistrationOptions,
  verifyRegistrationResponse,
  generateAuthenticationOptions,
  verifyAuthenticationResponse,
} from "@simplewebauthn/server";
import type {
  RegistrationResponseJSON,
  AuthenticationResponseJSON,
} from "@simplewebauthn/server";
import type { AuthConfig } from "./config.js";
import type { PasskeyStore, StoredCredential } from "./passkey-store.js";
import type { PasskeySummary, WebAuthnOptionsResponse } from "./dto.js";

export interface PasskeyUserRef {
  userId: string;
  /** Stable handle shown by the authenticator (username is ideal). */
  name: string;
  displayName: string;
}

export class PasskeyService {
  constructor(
    private readonly config: AuthConfig,
    private readonly store: PasskeyStore,
  ) {}

  private get rpID(): string {
    return this.config.webauthn.rpID;
  }

  // --- Registration ---------------------------------------------------------

  async registrationOptions(user: PasskeyUserRef): Promise<WebAuthnOptionsResponse> {
    const existing = await this.store.listDescriptors(user.userId);
    const options = await generateRegistrationOptions({
      rpName: this.config.webauthn.rpName,
      rpID: this.rpID,
      userName: user.name,
      userDisplayName: user.displayName,
      userID: new TextEncoder().encode(user.userId),
      attestationType: "none",
      excludeCredentials: existing,
      authenticatorSelection: {
        residentKey: "preferred",
        userVerification: "preferred",
      },
    });
    const ceremonyId = randomUUID();
    await this.store.saveChallenge(
      { ceremonyId, userId: user.userId, challenge: options.challenge, type: "registration" },
      this.config.webauthn.challengeTtlSeconds,
    );
    return { ceremony_id: ceremonyId, options: options as unknown as Record<string, unknown> };
  }

  async verifyRegistration(
    userId: string,
    ceremonyId: string,
    response: Record<string, unknown>,
    label: string | undefined,
  ): Promise<PasskeySummary> {
    const challenge = await this.store.consumeChallenge(ceremonyId);
    if (!challenge || challenge.type !== "registration") {
      throw AppError.badRequest("Unknown or expired registration ceremony");
    }
    if (challenge.userId !== userId) {
      throw AppError.forbidden("Registration ceremony does not belong to this user");
    }

    let verification;
    try {
      verification = await verifyRegistrationResponse({
        response: response as unknown as RegistrationResponseJSON,
        expectedChallenge: challenge.challenge,
        expectedOrigin: this.config.webauthn.origins,
        expectedRPID: this.rpID,
        requireUserVerification: false,
      });
    } catch (e) {
      throw AppError.badRequest(`Passkey registration failed: ${(e as Error).message}`);
    }

    if (!verification.verified || !verification.registrationInfo) {
      throw AppError.badRequest("Passkey registration could not be verified");
    }

    const info = verification.registrationInfo;
    const stored = await this.store.addCredential({
      credentialId: info.credential.id,
      userId,
      publicKey: info.credential.publicKey,
      counter: info.credential.counter,
      deviceType: info.credentialDeviceType,
      backedUp: info.credentialBackedUp,
      transports: info.credential.transports ?? null,
      label: label ?? null,
    });
    return toSummary(stored);
  }

  // --- Authentication -------------------------------------------------------

  async authenticationOptions(userId: string | null): Promise<WebAuthnOptionsResponse> {
    const allowCredentials = userId ? await this.store.listDescriptors(userId) : undefined;
    const options = await generateAuthenticationOptions({
      rpID: this.rpID,
      userVerification: "preferred",
      ...(allowCredentials && allowCredentials.length > 0 ? { allowCredentials } : {}),
    });
    const ceremonyId = randomUUID();
    await this.store.saveChallenge(
      { ceremonyId, userId, challenge: options.challenge, type: "authentication" },
      this.config.webauthn.challengeTtlSeconds,
    );
    return { ceremony_id: ceremonyId, options: options as unknown as Record<string, unknown> };
  }

  /** Verify an assertion; returns the authenticated user id on success. */
  async verifyAuthentication(
    ceremonyId: string,
    response: Record<string, unknown>,
  ): Promise<{ userId: string }> {
    const challenge = await this.store.consumeChallenge(ceremonyId);
    if (!challenge || challenge.type !== "authentication") {
      throw AppError.badRequest("Unknown or expired authentication ceremony");
    }

    const credentialId = typeof response.id === "string" ? response.id : null;
    if (!credentialId) throw AppError.badRequest("Malformed authentication response");

    const credential = await this.store.getCredential(credentialId);
    if (!credential) throw AppError.unauthorized("Unrecognized passkey");
    if (challenge.userId && challenge.userId !== credential.userId) {
      throw AppError.unauthorized("Passkey does not match the requested account");
    }

    let verification;
    try {
      verification = await verifyAuthenticationResponse({
        response: response as unknown as AuthenticationResponseJSON,
        expectedChallenge: challenge.challenge,
        expectedOrigin: this.config.webauthn.origins,
        expectedRPID: this.rpID,
        requireUserVerification: false,
        credential: {
          id: credential.credentialId,
          publicKey: credential.publicKey,
          counter: credential.counter,
          transports: credential.transports ?? undefined,
        },
      });
    } catch (e) {
      throw AppError.unauthorized(`Passkey authentication failed: ${(e as Error).message}`);
    }

    if (!verification.verified) throw AppError.unauthorized("Passkey authentication could not be verified");

    // Advance the replay counter to the authenticator's reported value.
    await this.store.advanceCounter(credential.credentialId, verification.authenticationInfo.newCounter);
    return { userId: credential.userId };
  }

  // --- Management -----------------------------------------------------------

  async list(userId: string): Promise<PasskeySummary[]> {
    return (await this.store.listByUser(userId)).map(toSummary);
  }

  async remove(userId: string, credentialId: string): Promise<void> {
    const ok = await this.store.deleteCredential(userId, credentialId);
    if (!ok) throw AppError.notFound("Passkey not found");
  }
}

function toSummary(c: StoredCredential): PasskeySummary {
  return {
    credential_id: c.credentialId,
    label: c.label,
    device_type: c.deviceType,
    backed_up: c.backedUp,
    created_at: c.createdAt,
    last_used_at: c.lastUsedAt,
  };
}
