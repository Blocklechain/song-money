/**
 * Direct-to-storage asset upload (SPEC §15, §20). The API issues a presigned
 * PUT; the client sends the bytes straight to storage (R2 in prod, the labeled
 * dev object sink locally) — the API never proxies large uploads. Audio is
 * ALWAYS the artist's own uploaded master (SPEC §13); nothing here fetches from
 * Spotify/SoundCloud.
 */
import { PresignUploadResponse, type UploadAssetKind } from "@songmoney/contracts";
import type { ApiClient } from "@/lib/api";

export interface UploadResult {
  assetId: string;
  deduplicated: boolean;
}

/**
 * Presign + upload one file, returning the stored `asset_id` to attach to a
 * song. When the content hash already exists the PUT is skipped (dedupe).
 */
export async function uploadAsset(
  api: ApiClient,
  kind: UploadAssetKind,
  file: File,
  opts: { signal?: AbortSignal } = {},
): Promise<UploadResult> {
  const presign = await api.request("/uploads/presign", {
    method: "POST",
    body: {
      kind,
      file_name: file.name,
      content_type: file.type || "application/octet-stream",
      size_bytes: file.size,
    },
    schema: PresignUploadResponse,
    signal: opts.signal,
  });

  if (!presign.deduplicated) {
    const res = await fetch(presign.upload_url, {
      method: "PUT",
      headers: presign.required_headers,
      body: file,
      signal: opts.signal,
    });
    if (!res.ok) {
      throw new Error(`Upload to storage failed (${res.status} ${res.statusText}).`);
    }
  }

  return { assetId: presign.asset_id, deduplicated: presign.deduplicated };
}
