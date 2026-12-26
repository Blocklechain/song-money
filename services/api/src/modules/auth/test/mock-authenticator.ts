/**
 * A minimal software WebAuthn authenticator for tests (SPEC §23: passkey
 * registration round-trip with a mock authenticator).
 *
 * This is TEST-ONLY code that plays the role the browser + platform
 * authenticator play in a real ceremony: it produces the attestation and
 * assertion JSON structures that `@simplewebauthn/server` then verifies. The
 * authoritative verification is still performed by the production library; this
 * helper never verifies anything. It uses Node's WebCrypto (P-256 / ES256) and
 * the library's own byte helpers — not a hand-rolled crypto implementation.
 */
import { createHash, generateKeyPairSync, sign as nodeSign, randomBytes, type KeyObject } from "node:crypto";
import { isoCBOR, isoUint8Array, isoBase64URL } from "@simplewebauthn/server/helpers";
import type {
  PublicKeyCredentialCreationOptionsJSON,
  PublicKeyCredentialRequestOptionsJSON,
  RegistrationResponseJSON,
  AuthenticationResponseJSON,
} from "@simplewebauthn/server";

const AAGUID = new Uint8Array(16); // all-zero AAGUID (self/none attestation)

function u16(n: number): Uint8Array {
  return new Uint8Array([(n >> 8) & 0xff, n & 0xff]);
}
function u32(n: number): Uint8Array {
  return new Uint8Array([(n >> 24) & 0xff, (n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff]);
}
function sha256(data: Uint8Array): Uint8Array {
  return new Uint8Array(createHash("sha256").update(data).digest());
}

export class MockAuthenticator {
  private readonly privateKey: KeyObject;
  private readonly cosePublicKey: Uint8Array;
  readonly credentialId: Uint8Array;
  private signCount = 0;

  constructor() {
    const { publicKey, privateKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
    this.privateKey = privateKey;
    this.credentialId = new Uint8Array(randomBytes(20));

    const jwk = publicKey.export({ format: "jwk" }) as { x: string; y: string };
    const x = isoBase64URL.toBuffer(jwk.x);
    const y = isoBase64URL.toBuffer(jwk.y);
    // COSE_Key (EC2 / ES256 / P-256). Integer keys → CBOR Map.
    this.cosePublicKey = isoCBOR.encode(
      new Map<number, number | Uint8Array>([
        [1, 2], // kty: EC2
        [3, -7], // alg: ES256
        [-1, 1], // crv: P-256
        [-2, x], // x
        [-3, y], // y
      ]),
    );
  }

  /** Produce a RegistrationResponseJSON for a creation-options challenge. */
  attestation(
    options: PublicKeyCredentialCreationOptionsJSON,
    origin: string,
  ): RegistrationResponseJSON {
    const rpIdHash = sha256(isoUint8Array.fromUTF8String(options.rp.id ?? ""));
    const flags = new Uint8Array([0x45]); // UP | UV | AT
    const attestedCredentialData = isoUint8Array.concat([
      AAGUID,
      u16(this.credentialId.length),
      this.credentialId,
      this.cosePublicKey,
    ]);
    const authData = isoUint8Array.concat([rpIdHash, flags, u32(this.signCount), attestedCredentialData]);

    const clientDataJSON = JSON.stringify({
      type: "webauthn.create",
      challenge: options.challenge,
      origin,
      crossOrigin: false,
    });

    // CBOR map for a "none"-format attestation object.
    const attObj = new Map<string, string | Uint8Array | Map<string, never>>([
      ["fmt", "none"],
      ["attStmt", new Map<string, never>()],
      ["authData", authData],
    ]);
    const attestationObject = isoCBOR.encode(attObj as Parameters<typeof isoCBOR.encode>[0]);

    const credIdB64 = isoBase64URL.fromBuffer(this.credentialId);
    return {
      id: credIdB64,
      rawId: credIdB64,
      response: {
        clientDataJSON: isoBase64URL.fromBuffer(isoUint8Array.fromUTF8String(clientDataJSON)),
        attestationObject: isoBase64URL.fromBuffer(attestationObject),
        transports: ["internal"],
      },
      clientExtensionResults: {},
      type: "public-key",
      authenticatorAttachment: "platform",
    };
  }

  /** Produce an AuthenticationResponseJSON for a request-options challenge. */
  assertion(
    options: PublicKeyCredentialRequestOptionsJSON,
    origin: string,
    userHandle?: Uint8Array,
  ): AuthenticationResponseJSON {
    this.signCount += 1;
    const rpIdHash = sha256(isoUint8Array.fromUTF8String(options.rpId ?? ""));
    const flags = new Uint8Array([0x05]); // UP | UV
    const authData = isoUint8Array.concat([rpIdHash, flags, u32(this.signCount)]);

    const clientDataJSON = JSON.stringify({
      type: "webauthn.get",
      challenge: options.challenge,
      origin,
      crossOrigin: false,
    });
    const clientDataBytes = isoUint8Array.fromUTF8String(clientDataJSON);
    const clientDataHash = sha256(clientDataBytes);

    // ES256 assertion signature over authData || SHA-256(clientDataJSON) (DER).
    const signature = new Uint8Array(
      nodeSign("sha256", Buffer.from(isoUint8Array.concat([authData, clientDataHash])), this.privateKey),
    );

    const credIdB64 = isoBase64URL.fromBuffer(this.credentialId);
    return {
      id: credIdB64,
      rawId: credIdB64,
      response: {
        clientDataJSON: isoBase64URL.fromBuffer(clientDataBytes),
        authenticatorData: isoBase64URL.fromBuffer(authData),
        signature: isoBase64URL.fromBuffer(signature),
        ...(userHandle ? { userHandle: isoBase64URL.fromBuffer(userHandle) } : {}),
      },
      clientExtensionResults: {},
      type: "public-key",
      authenticatorAttachment: "platform",
    };
  }
}
