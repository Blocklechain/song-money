import { describe, expect, it } from "vitest";
import { buildChartKey, buildUploadKey, safeExtension } from "./keys";

describe("safeExtension", () => {
  it("extracts a lowercase extension", () => {
    expect(safeExtension("Track.WAV")).toBe("wav");
    expect(safeExtension("cover.png")).toBe("png");
  });
  it("returns empty for no/garbage extension", () => {
    expect(safeExtension("noext")).toBe("");
    expect(safeExtension("trailing.")).toBe("");
    expect(safeExtension("x." + "a".repeat(20))).toBe("");
  });
  it("strips non-alphanumeric characters", () => {
    expect(safeExtension("a.w4v!")).toBe("w4v");
  });
});

describe("buildUploadKey", () => {
  it("groups by artist and kind and embeds the asset id", () => {
    const key = buildUploadKey({ artistId: "artist-1", kind: "master", assetId: "asset-9", fileName: "song.wav" });
    expect(key).toBe("artists/artist-1/master/asset-9.wav");
  });
  it("omits the extension when the file name has none", () => {
    const key = buildUploadKey({ artistId: "a", kind: "artwork", assetId: "id" });
    expect(key).toBe("artists/a/artwork/id");
  });
  it("never lets a hostile file name inject path segments", () => {
    const key = buildUploadKey({ artistId: "a", kind: "master", assetId: "id", fileName: "../../etc/passwd" });
    // The extension parser only takes an alnum suffix; no slashes leak in.
    expect(key.startsWith("artists/a/master/id")).toBe(true);
    expect(key.includes("..")).toBe(false);
  });
});

describe("buildChartKey", () => {
  it("is deterministic per song/difficulty/version", () => {
    expect(buildChartKey({ songId: "s1", difficulty: "easy", chartVersion: 2 })).toBe(
      "songs/s1/charts/easy.v2.json",
    );
  });
});
