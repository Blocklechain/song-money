import { describe, expect, it } from "vitest";
import {
  authenticationToJSON,
  base64urlToBytes,
  bufferToBase64url,
  isPasskeySupported,
  registrationToJSON,
  toCreationOptions,
  toRequestOptions,
} from "./webauthn";

describe("webauthn encoding helpers", () => {
  it("round-trips arbitrary bytes through base64url (no padding, url-safe)", () => {
    const bytes = new Uint8Array([0, 1, 2, 250, 251, 252, 253, 254, 255, 62, 63]);
    const encoded = bufferToBase64url(bytes);
    expect(encoded).not.toMatch(/[+/=]/); // url-safe, unpadded
    expect(Array.from(base64urlToBytes(encoded))).toEqual(Array.from(bytes));
  });

  it("decodes a known base64url string", () => {
    // "hello" → aGVsbG8
    expect(new TextDecoder().decode(base64urlToBytes("aGVsbG8"))).toBe("hello");
  });

  it("decodes base64url binary fields in creation options", () => {
    const options = toCreationOptions({
      challenge: bufferToBase64url(new Uint8Array([9, 8, 7])),
      rp: { name: "song.money" },
      pubKeyCredParams: [],
      user: { id: bufferToBase64url(new Uint8Array([1, 2, 3])), name: "a", displayName: "A" },
      excludeCredentials: [{ id: bufferToBase64url(new Uint8Array([4, 5])), type: "public-key" }],
    });
    expect(options.challenge).toBeInstanceOf(Uint8Array);
    expect(Array.from(options.user.id as Uint8Array)).toEqual([1, 2, 3]);
    expect(options.excludeCredentials?.[0]?.id).toBeInstanceOf(Uint8Array);
  });

  it("decodes allowCredentials in request options", () => {
    const options = toRequestOptions({
      challenge: bufferToBase64url(new Uint8Array([1])),
      allowCredentials: [{ id: bufferToBase64url(new Uint8Array([7, 7])), type: "public-key" }],
    });
    expect(Array.from(options.allowCredentials?.[0]?.id as Uint8Array)).toEqual([7, 7]);
  });

  it("serializes a registration credential into the server JSON shape", () => {
    const fake = {
      id: "cred-id",
      rawId: new Uint8Array([1, 2, 3]).buffer,
      type: "public-key",
      authenticatorAttachment: "platform",
      getClientExtensionResults: () => ({}),
      response: {
        clientDataJSON: new Uint8Array([10]).buffer,
        attestationObject: new Uint8Array([20]).buffer,
        getTransports: () => ["internal"],
      },
    } as unknown as PublicKeyCredential;
    const json = registrationToJSON(fake) as Record<string, unknown>;
    expect(json.id).toBe("cred-id");
    expect(json.rawId).toBe(bufferToBase64url(new Uint8Array([1, 2, 3])));
    const response = json.response as Record<string, unknown>;
    expect(response.attestationObject).toBe(bufferToBase64url(new Uint8Array([20])));
    expect(response.transports).toEqual(["internal"]);
  });

  it("serializes an authentication credential including userHandle", () => {
    const fake = {
      id: "cred-id",
      rawId: new Uint8Array([1]).buffer,
      type: "public-key",
      getClientExtensionResults: () => ({}),
      response: {
        clientDataJSON: new Uint8Array([1]).buffer,
        authenticatorData: new Uint8Array([2]).buffer,
        signature: new Uint8Array([3]).buffer,
        userHandle: new Uint8Array([4]).buffer,
      },
    } as unknown as PublicKeyCredential;
    const json = authenticationToJSON(fake) as Record<string, unknown>;
    const response = json.response as Record<string, unknown>;
    expect(response.signature).toBe(bufferToBase64url(new Uint8Array([3])));
    expect(response.userHandle).toBe(bufferToBase64url(new Uint8Array([4])));
  });

  it("reports passkeys unsupported when the platform lacks WebAuthn (jsdom)", () => {
    // jsdom provides no PublicKeyCredential / navigator.credentials.
    expect(isPasskeySupported()).toBe(false);
  });
});
