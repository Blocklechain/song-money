import { describe, expect, it } from "vitest";
import { checkUpload, type UploadLimits } from "./limits";

const limits: UploadLimits = {
  maxAudioBytes: 1000,
  maxArtworkBytes: 500,
  allowedAudioTypes: ["audio/wav", "audio/mpeg"],
  allowedArtworkTypes: ["image/png", "image/jpeg"],
};

describe("checkUpload", () => {
  it("accepts a valid master", () => {
    expect(checkUpload({ kind: "master", contentType: "audio/wav", sizeBytes: 900 }, limits)).toEqual({
      valid: true,
    });
  });

  it("accepts a valid artwork", () => {
    expect(checkUpload({ kind: "artwork", contentType: "image/png", sizeBytes: 100 }, limits)).toEqual({
      valid: true,
    });
  });

  it("normalizes content-type with parameters and casing", () => {
    expect(
      checkUpload({ kind: "master", contentType: "AUDIO/WAV; charset=binary", sizeBytes: 10 }, limits),
    ).toEqual({ valid: true });
  });

  it("rejects an unsupported audio type", () => {
    const r = checkUpload({ kind: "master", contentType: "audio/flac", sizeBytes: 10 }, limits);
    expect(r.valid).toBe(false);
    if (!r.valid) expect(r.reason).toBe("unsupported_type");
  });

  it("rejects an image type submitted as a master", () => {
    const r = checkUpload({ kind: "master", contentType: "image/png", sizeBytes: 10 }, limits);
    expect(r.valid).toBe(false);
    if (!r.valid) expect(r.reason).toBe("unsupported_type");
  });

  it("rejects an oversize master against the env-driven limit", () => {
    const r = checkUpload({ kind: "master", contentType: "audio/wav", sizeBytes: 1001 }, limits);
    expect(r.valid).toBe(false);
    if (!r.valid) expect(r.reason).toBe("too_large");
  });

  it("applies the artwork size limit independently", () => {
    const r = checkUpload({ kind: "artwork", contentType: "image/png", sizeBytes: 501 }, limits);
    expect(r.valid).toBe(false);
    if (!r.valid) expect(r.reason).toBe("too_large");
  });

  it("rejects a non-positive size", () => {
    const r = checkUpload({ kind: "master", contentType: "audio/wav", sizeBytes: 0 }, limits);
    expect(r.valid).toBe(false);
    if (!r.valid) expect(r.reason).toBe("invalid_size");
  });
});
