/**
 * Deterministic object-key layout for the private bucket. Keys are grouped by
 * artist and asset kind so lifecycle/ACL rules can target prefixes, and are
 * opaque + unguessable (they embed a uuid), never derived from user input.
 */
import type { StorageAssetKind } from "./types.js";

/** Safe filename extension from a client-provided file name (lowercase, <=10). */
export function safeExtension(fileName: string): string {
  const dot = fileName.lastIndexOf(".");
  if (dot === -1 || dot === fileName.length - 1) return "";
  const ext = fileName
    .slice(dot + 1)
    .toLowerCase()
    .replace(/[^a-z0-9]/g, "");
  return ext.length === 0 || ext.length > 10 ? "" : ext;
}

/**
 * Build the storage key for an uploaded asset. `assetId` is the song_assets.id
 * (a uuid) so the key is globally unique and stable.
 */
export function buildUploadKey(args: {
  artistId: string;
  kind: StorageAssetKind;
  assetId: string;
  fileName?: string;
}): string {
  const ext = args.fileName ? safeExtension(args.fileName) : "";
  const leaf = ext ? `${args.assetId}.${ext}` : args.assetId;
  return `artists/${args.artistId}/${args.kind}/${leaf}`;
}

/** Key for a generated chart JSON (written server-side by the pipeline). */
export function buildChartKey(args: { songId: string; difficulty: string; chartVersion: number }): string {
  return `songs/${args.songId}/charts/${args.difficulty}.v${args.chartVersion}.json`;
}
