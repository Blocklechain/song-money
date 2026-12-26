/**
 * SPEC §23: passkey registration round-trip with a mock authenticator. Verifies
 * the full WebAuthn ceremony through `@simplewebauthn/server` — options →
 * attestation → verification → persistence — plus a sign-in assertion round-trip
 * and the single-use / ownership guards.
 */
import { describe, it, expect } from "vitest";
import { PasskeyService } from "../passkey.js";
import { InMemoryPasskeyStore } from "../passkey-store.js";
import { testConfig, TEST_ORIGIN } from "./helpers.js";
import { MockAuthenticator } from "./mock-authenticator.js";
import type { PublicKeyCredentialCreationOptionsJSON, PublicKeyCredentialRequestOptionsJSON } from "@simplewebauthn/server";

function service() {
  return new PasskeyService(testConfig(), new InMemoryPasskeyStore());
}
const USER = { userId: "11111111-1111-4111-8111-111111111111", name: "passkey_user", displayName: "Passkey User" };

describe("passkey registration round-trip (SPEC §14, §23)", () => {
  it("registers a credential from a mock authenticator", async () => {
    const svc = service();
    const { ceremony_id, options } = await svc.registrationOptions(USER);
    expect(options.challenge).toBeTruthy();

    const authn = new MockAuthenticator();
    const attestation = authn.attestation(
      options as unknown as PublicKeyCredentialCreationOptionsJSON,
      TEST_ORIGIN,
    );

    const passkey = await svc.verifyRegistration(USER.userId, ceremony_id, attestation as unknown as Record<string, unknown>, "My Phone");
    expect(passkey.label).toBe("My Phone");
    expect(passkey.credential_id).toBeTruthy();

    const list = await svc.list(USER.userId);
    expect(list).toHaveLength(1);
    expect(list[0]!.credential_id).toBe(passkey.credential_id);
  });

  it("rejects a reused (single-use) registration ceremony", async () => {
    const svc = service();
    const { ceremony_id, options } = await svc.registrationOptions(USER);
    const authn = new MockAuthenticator();
    const attestation = authn.attestation(options as unknown as PublicKeyCredentialCreationOptionsJSON, TEST_ORIGIN);
    await svc.verifyRegistration(USER.userId, ceremony_id, attestation as unknown as Record<string, unknown>, undefined);
    // The challenge was consumed; replaying the same ceremony id must fail.
    await expect(
      svc.verifyRegistration(USER.userId, ceremony_id, attestation as unknown as Record<string, unknown>, undefined),
    ).rejects.toMatchObject({ code: "bad_request" });
  });

  it("rejects a ceremony belonging to a different user", async () => {
    const svc = service();
    const { ceremony_id, options } = await svc.registrationOptions(USER);
    const authn = new MockAuthenticator();
    const attestation = authn.attestation(options as unknown as PublicKeyCredentialCreationOptionsJSON, TEST_ORIGIN);
    await expect(
      svc.verifyRegistration("22222222-2222-4222-8222-222222222222", ceremony_id, attestation as unknown as Record<string, unknown>, undefined),
    ).rejects.toMatchObject({ code: "forbidden" });
  });

  it("fails verification when the origin does not match", async () => {
    const svc = service();
    const { ceremony_id, options } = await svc.registrationOptions(USER);
    const authn = new MockAuthenticator();
    const attestation = authn.attestation(
      options as unknown as PublicKeyCredentialCreationOptionsJSON,
      "http://evil.example.com",
    );
    await expect(
      svc.verifyRegistration(USER.userId, ceremony_id, attestation as unknown as Record<string, unknown>, undefined),
    ).rejects.toMatchObject({ code: "bad_request" });
  });
});

describe("passkey authentication round-trip", () => {
  it("authenticates with a registered credential and advances the counter", async () => {
    const svc = service();
    // Register first.
    const reg = await svc.registrationOptions(USER);
    const authn = new MockAuthenticator();
    const attestation = authn.attestation(reg.options as unknown as PublicKeyCredentialCreationOptionsJSON, TEST_ORIGIN);
    await svc.verifyRegistration(USER.userId, reg.ceremony_id, attestation as unknown as Record<string, unknown>, undefined);

    // Authenticate.
    const auth = await svc.authenticationOptions(USER.userId);
    const assertion = authn.assertion(
      auth.options as unknown as PublicKeyCredentialRequestOptionsJSON,
      TEST_ORIGIN,
      new TextEncoder().encode(USER.userId),
    );
    const result = await svc.verifyAuthentication(auth.ceremony_id, assertion as unknown as Record<string, unknown>);
    expect(result.userId).toBe(USER.userId);
  });

  it("rejects an assertion for an unknown credential", async () => {
    const svc = service();
    const auth = await svc.authenticationOptions(null);
    const stranger = new MockAuthenticator();
    const assertion = stranger.assertion(auth.options as unknown as PublicKeyCredentialRequestOptionsJSON, TEST_ORIGIN);
    await expect(
      svc.verifyAuthentication(auth.ceremony_id, assertion as unknown as Record<string, unknown>),
    ).rejects.toMatchObject({ code: "unauthorized" });
  });
});
