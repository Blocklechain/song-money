/**
 * The server-side IAP RECEIPT-VERIFIER SEAM (SPEC §10, §24 dev adapters).
 *
 * Real StoreKit verification cannot be exercised without an Apple Developer /
 * App Store Connect account and a device, so verification is an interface with
 * two implementations:
 *   - `AppleReceiptVerifier` — the PRODUCTION adapter. Its `verify()` SIGNATURE
 *     is defined here; the body validates an App Store Server API JWS (or the
 *     legacy verifyReceipt payload). It is a clearly-labeled stub that THROWS
 *     until Apple credentials are configured — never a silent mock.
 *   - `DevReceiptVerifier` — a clearly-labeled DEVELOPMENT adapter that accepts
 *     only explicitly-marked sandbox/test receipts (`DEV-SANDBOX.<base64url>`).
 *     It refuses to run under NODE_ENV=production and logs that it is active.
 *
 * A verifier NEVER fabricates a real purchase: the dev adapter's receipts are
 * self-describing test tokens, and it reports `environment: "sandbox"`.
 */
import { AppError } from "@songmoney/shared";
import { logger } from "../../logger.js";
import type { IapVerifierConfig } from "./config.js";

/** The normalized result of verifying one StoreKit transaction. */
export interface VerifiedTransaction {
  valid: boolean;
  product_id: string;
  transaction_id: string;
  original_transaction_id: string | null;
  environment: "production" | "sandbox";
  /** Set when Apple reports the transaction reversed. */
  revocation: "refunded" | "revoked" | null;
}

/** The payload handed to a verifier (subset of `IapValidateRequest`). */
export interface VerifyInput {
  product_id: string;
  transaction_id: string;
  original_transaction_id?: string | null;
  signed_transaction?: string | null;
  receipt_data?: string | null;
  environment?: "production" | "sandbox";
}

/** The seam every IAP grant flows through. */
export interface ReceiptVerifier {
  readonly name: string;
  verify(input: VerifyInput): Promise<VerifiedTransaction>;
}

const DEV_PREFIX = "DEV-SANDBOX.";

/** Shape a dev sandbox receipt encodes (base64url JSON after the prefix). */
interface DevReceiptPayload {
  product_id: string;
  transaction_id: string;
  original_transaction_id?: string | null;
  revocation?: "refunded" | "revoked" | null;
}

/**
 * Parse a `DEV-SANDBOX.<base64url(json)>` token (PURE). Returns null when the
 * token is not a dev receipt or is malformed. Build such a token for tests with
 * `encodeDevReceipt`.
 */
export function parseDevReceipt(token: string | null | undefined): DevReceiptPayload | null {
  if (!token || !token.startsWith(DEV_PREFIX)) return null;
  const b64 = token.slice(DEV_PREFIX.length);
  try {
    const json = Buffer.from(b64, "base64url").toString("utf8");
    const parsed = JSON.parse(json) as DevReceiptPayload;
    if (typeof parsed.product_id !== "string" || typeof parsed.transaction_id !== "string") return null;
    return parsed;
  } catch {
    return null;
  }
}

/** Encode a labeled dev sandbox receipt token (test/dev helper — PURE). */
export function encodeDevReceipt(payload: DevReceiptPayload): string {
  return DEV_PREFIX + Buffer.from(JSON.stringify(payload), "utf8").toString("base64url");
}

/**
 * DEVELOPMENT adapter. Accepts ONLY `DEV-SANDBOX.` receipts whose encoded
 * product/transaction ids match the request, so local testing (and the
 * free-grant-based Phase-3 acceptance) never needs Apple. Everything else is
 * reported `valid: false`.
 */
export class DevReceiptVerifier implements ReceiptVerifier {
  readonly name = "dev-sandbox";

  verify(input: VerifyInput): Promise<VerifiedTransaction> {
    const token = input.signed_transaction ?? input.receipt_data ?? null;
    const payload = parseDevReceipt(token);
    const matches =
      payload !== null &&
      payload.product_id === input.product_id &&
      payload.transaction_id === input.transaction_id;

    return Promise.resolve({
      valid: matches,
      product_id: input.product_id,
      transaction_id: input.transaction_id,
      original_transaction_id: payload?.original_transaction_id ?? input.original_transaction_id ?? null,
      environment: "sandbox",
      revocation: payload?.revocation ?? null,
    });
  }
}

/**
 * PRODUCTION adapter (signature only). `verify()` must:
 *   1. Prefer StoreKit 2: parse the JWS `signed_transaction`, verify the x5c
 *      certificate chain up to Apple's root CA, and read the decoded payload.
 *   2. Fallback to StoreKit 1: POST `receipt_data` to the App Store verifyReceipt
 *      endpoint (prod, retrying sandbox on status 21007).
 *   3. Assert bundle id == APPLE_IAP_BUNDLE_ID and product id == request.
 *   4. Map `revocationReason` / refund to `revocation`.
 * Requires Apple credentials (reality gate), so it throws until configured.
 */
export class AppleReceiptVerifier implements ReceiptVerifier {
  readonly name = "apple";
  constructor(private readonly config: IapVerifierConfig) {}

  async verify(_input: VerifyInput): Promise<VerifiedTransaction> {
    if (!this.config.appleConfigured) {
      throw AppError.internal(
        "Apple IAP verification is not configured. Set APPLE_IAP_BUNDLE_ID, " +
          "APPLE_IAP_ISSUER_ID, APPLE_IAP_KEY_ID and APPLE_IAP_PRIVATE_KEY, or run " +
          "the dev verifier (IAP_VERIFIER=dev) for local sandbox testing.",
      );
    }
    // Build agents implement JWS x5c verification + verifyReceipt fallback here.
    throw AppError.internal("AppleReceiptVerifier.verify is not implemented yet");
  }
}

/** Choose the verifier from config; refuse the dev adapter in production. */
export function createReceiptVerifier(config: IapVerifierConfig): ReceiptVerifier {
  if (config.verifier === "apple") return new AppleReceiptVerifier(config);
  if (config.isProduction) {
    throw AppError.internal("IAP_VERIFIER=dev is forbidden under NODE_ENV=production");
  }
  logger().warn("IAP: using the DEV sandbox receipt verifier (not production Apple verification)", {
    verifier: "dev-sandbox",
  });
  return new DevReceiptVerifier();
}
