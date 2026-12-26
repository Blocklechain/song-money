/**
 * AWS Signature Version 4 — query-string presigner for S3-compatible object
 * stores (Cloudflare R2). Self-contained (node:crypto only) so the storage
 * client needs no AWS SDK dependency (keeps the API's dependency surface small;
 * see services/api/src/storage/README.md). Implements the presigned-URL variant
 * with an UNSIGNED-PAYLOAD body hash, which is exactly what a browser/client
 * PUT or GET against a presigned URL uses.
 *
 * Reference: AWS "Signature Version 4" — Authenticating Requests: Using Query
 * Parameters. R2 speaks the same protocol with region "auto", service "s3".
 */
import { createHash, createHmac } from "node:crypto";

export interface SigV4Credentials {
  accessKeyId: string;
  secretAccessKey: string;
  /** R2 uses "auto". */
  region: string;
  /** Always "s3" for object storage. */
  service: string;
}

export interface PresignParams {
  method: "PUT" | "GET" | "HEAD";
  /** Full https endpoint for the object, e.g. https://acct.r2.cloudflarestorage.com */
  endpoint: string;
  /** Path-style object path WITHOUT leading encoding, e.g. "/bucket/path/to/key". */
  path: string;
  /** Seconds the URL remains valid (1..604800). */
  expiresInSeconds: number;
  /** Extra query params to sign (e.g. response-content-type). */
  query?: Record<string, string>;
  credentials: SigV4Credentials;
  /** Override "now" for deterministic testing. */
  now?: Date;
}

const UNSIGNED_PAYLOAD = "UNSIGNED-PAYLOAD";
const ALGORITHM = "AWS4-HMAC-SHA256";

/**
 * RFC-3986 URI encoding as AWS requires: encode every byte except the
 * unreserved set A-Z a-z 0-9 - _ . ~. When `encodeSlash` is false, "/" is kept
 * literal (used for the canonical path).
 */
export function uriEncode(input: string, encodeSlash = true): string {
  let out = "";
  for (const ch of Buffer.from(input, "utf8")) {
    const c = String.fromCharCode(ch);
    if (
      (ch >= 0x41 && ch <= 0x5a) || // A-Z
      (ch >= 0x61 && ch <= 0x7a) || // a-z
      (ch >= 0x30 && ch <= 0x39) || // 0-9
      c === "-" ||
      c === "_" ||
      c === "." ||
      c === "~"
    ) {
      out += c;
    } else if (c === "/" && !encodeSlash) {
      out += c;
    } else {
      out += `%${ch.toString(16).toUpperCase().padStart(2, "0")}`;
    }
  }
  return out;
}

function sha256Hex(data: string): string {
  return createHash("sha256").update(data, "utf8").digest("hex");
}

function hmac(key: Buffer | string, data: string): Buffer {
  return createHmac("sha256", key).update(data, "utf8").digest();
}

function amzDates(now: Date): { amzDate: string; dateStamp: string } {
  // YYYYMMDDTHHMMSSZ and YYYYMMDD in UTC.
  const iso = now.toISOString().replace(/[:-]|\.\d{3}/g, "");
  const amzDate = `${iso.slice(0, 15)}Z`;
  const dateStamp = amzDate.slice(0, 8);
  return { amzDate, dateStamp };
}

function signingKey(secret: string, dateStamp: string, region: string, service: string): Buffer {
  const kDate = hmac(`AWS4${secret}`, dateStamp);
  const kRegion = hmac(kDate, region);
  const kService = hmac(kRegion, service);
  return hmac(kService, "aws4_request");
}

/** Build a presigned URL for a single object operation. */
export function presignUrl(params: PresignParams): string {
  const { method, endpoint, path, expiresInSeconds, credentials } = params;
  if (expiresInSeconds < 1 || expiresInSeconds > 604800) {
    throw new RangeError(`expiresInSeconds out of range (1..604800): ${expiresInSeconds}`);
  }
  const now = params.now ?? new Date();
  const { amzDate, dateStamp } = amzDates(now);
  const { region, service, accessKeyId, secretAccessKey } = credentials;

  const url = new URL(endpoint);
  const host = url.host;
  const credentialScope = `${dateStamp}/${region}/${service}/aws4_request`;

  // Canonical (sorted) query string. All presign params live in the query.
  const queryParams: Record<string, string> = {
    "X-Amz-Algorithm": ALGORITHM,
    "X-Amz-Credential": `${accessKeyId}/${credentialScope}`,
    "X-Amz-Date": amzDate,
    "X-Amz-Expires": String(expiresInSeconds),
    "X-Amz-SignedHeaders": "host",
    ...(params.query ?? {}),
  };

  const canonicalQuery = Object.keys(queryParams)
    .sort()
    .map((k) => `${uriEncode(k)}=${uriEncode(queryParams[k]!)}`)
    .join("&");

  const canonicalHeaders = `host:${host}\n`;
  const signedHeaders = "host";
  const canonicalPath = uriEncode(path, false);

  const canonicalRequest = [
    method,
    canonicalPath,
    canonicalQuery,
    canonicalHeaders,
    signedHeaders,
    UNSIGNED_PAYLOAD,
  ].join("\n");

  const stringToSign = [ALGORITHM, amzDate, credentialScope, sha256Hex(canonicalRequest)].join("\n");

  const key = signingKey(secretAccessKey, dateStamp, region, service);
  const signature = createHmac("sha256", key).update(stringToSign, "utf8").digest("hex");

  return `${url.origin}${canonicalPath}?${canonicalQuery}&X-Amz-Signature=${signature}`;
}
