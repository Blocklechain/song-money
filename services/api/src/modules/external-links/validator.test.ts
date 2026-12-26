import { describe, expect, it } from "vitest";
import { validateExternalLink } from "./validator";

describe("validateExternalLink — Spotify", () => {
  it("accepts a track link and parses kind + id", () => {
    const r = validateExternalLink("https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT");
    expect(r.valid).toBe(true);
    expect(r.provider).toBe("spotify");
    expect(r.kind).toBe("track");
    expect(r.resource_id).toBe("4cOdK2wGLETKBW3PvgPWqT");
    expect(r.normalized_url).toBe("https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT");
  });

  it("strips a locale segment and query string in normalization", () => {
    const r = validateExternalLink("https://open.spotify.com/intl-de/album/4aawyAB9vmqN3uQ7FjRGTy?si=xyz");
    expect(r.valid).toBe(true);
    expect(r.kind).toBe("album");
    expect(r.normalized_url).toBe("https://open.spotify.com/album/4aawyAB9vmqN3uQ7FjRGTy");
  });

  it("rejects a malformed Spotify id", () => {
    const r = validateExternalLink("https://open.spotify.com/track/short");
    expect(r.valid).toBe(false);
    expect(r.reason).toBe("unrecognized_resource");
  });
});

describe("validateExternalLink — SoundCloud", () => {
  it("accepts an artist link", () => {
    const r = validateExternalLink("https://soundcloud.com/some-artist");
    expect(r.valid).toBe(true);
    expect(r.kind).toBe("artist");
    expect(r.resource_id).toBe("some-artist");
  });
  it("accepts an artist/track link", () => {
    const r = validateExternalLink("https://soundcloud.com/some-artist/my-song");
    expect(r.valid).toBe(true);
    expect(r.kind).toBe("track");
  });
  it("accepts a set as an album", () => {
    const r = validateExternalLink("https://soundcloud.com/some-artist/sets/my-ep");
    expect(r.valid).toBe(true);
    expect(r.kind).toBe("album");
  });
});

describe("validateExternalLink — rejection (SPEC §13 allowlist)", () => {
  it("rejects a non-allowlisted host", () => {
    const r = validateExternalLink("https://evil.example.com/track/abc");
    expect(r.valid).toBe(false);
    expect(r.reason).toBe("host_not_allowlisted");
  });

  it("rejects a look-alike host (no substring matching)", () => {
    const r = validateExternalLink("https://open.spotify.com.evil.com/track/4cOdK2wGLETKBW3PvgPWqT");
    expect(r.valid).toBe(false);
    expect(r.reason).toBe("host_not_allowlisted");
  });

  it("rejects an http (non-https) scheme", () => {
    const r = validateExternalLink("http://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT");
    expect(r.valid).toBe(false);
    expect(r.reason).toBe("insecure_scheme");
  });

  it("rejects a garbage URL", () => {
    const r = validateExternalLink("not a url");
    expect(r.valid).toBe(false);
    expect(r.reason).toBe("invalid_url");
  });

  it("rejects when the declared provider disagrees with the host", () => {
    const r = validateExternalLink("https://soundcloud.com/some-artist", "spotify");
    expect(r.valid).toBe(false);
    expect(r.reason).toBe("provider_host_mismatch");
  });
});
