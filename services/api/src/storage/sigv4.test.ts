import { describe, expect, it } from "vitest";
import { presignUrl, uriEncode } from "./sigv4";

const creds = {
  accessKeyId: "AKIDEXAMPLE",
  secretAccessKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
  region: "auto",
  service: "s3",
};

describe("uriEncode", () => {
  it("leaves unreserved characters untouched", () => {
    expect(uriEncode("abcXYZ0129-_.~")).toBe("abcXYZ0129-_.~");
  });
  it("percent-encodes reserved characters", () => {
    expect(uriEncode("a b/c")).toBe("a%20b%2Fc");
  });
  it("preserves slashes when encodeSlash=false (path form)", () => {
    expect(uriEncode("/bucket/key name", false)).toBe("/bucket/key%20name");
  });
});

describe("presignUrl", () => {
  const base = {
    endpoint: "https://acct123.r2.cloudflarestorage.com",
    path: "/my-bucket/artists/a1/master/obj.wav",
    expiresInSeconds: 900,
    credentials: creds,
    now: new Date("2026-01-02T03:04:05.000Z"),
  } as const;

  it("is deterministic for the same inputs (byte-identical signature)", () => {
    const a = presignUrl({ method: "PUT", ...base });
    const b = presignUrl({ method: "PUT", ...base });
    expect(a).toBe(b);
  });

  it("produces a well-formed presigned URL with the required query params", () => {
    const url = presignUrl({ method: "PUT", ...base });
    const u = new URL(url);
    expect(u.origin).toBe("https://acct123.r2.cloudflarestorage.com");
    expect(u.pathname).toBe("/my-bucket/artists/a1/master/obj.wav");
    expect(u.searchParams.get("X-Amz-Algorithm")).toBe("AWS4-HMAC-SHA256");
    expect(u.searchParams.get("X-Amz-Expires")).toBe("900");
    expect(u.searchParams.get("X-Amz-SignedHeaders")).toBe("host");
    expect(u.searchParams.get("X-Amz-Credential")).toBe(
      "AKIDEXAMPLE/20260102/auto/s3/aws4_request",
    );
    expect(u.searchParams.get("X-Amz-Date")).toBe("20260102T030405Z");
    expect(u.searchParams.get("X-Amz-Signature")).toMatch(/^[0-9a-f]{64}$/);
  });

  it("changes the signature when the method changes", () => {
    const put = new URL(presignUrl({ method: "PUT", ...base })).searchParams.get("X-Amz-Signature");
    const get = new URL(presignUrl({ method: "GET", ...base })).searchParams.get("X-Amz-Signature");
    expect(put).not.toBe(get);
  });

  it("rejects an out-of-range expiry", () => {
    expect(() => presignUrl({ method: "GET", ...base, expiresInSeconds: 0 })).toThrow();
    expect(() => presignUrl({ method: "GET", ...base, expiresInSeconds: 604801 })).toThrow();
  });
});
