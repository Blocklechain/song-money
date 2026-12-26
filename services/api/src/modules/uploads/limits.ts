/**
 * Upload validation (SPEC §15, §20). File type + size limits are env-driven
 * (see .env.example: UPLOAD_* and SUPER_UPLOAD_*), never hardcoded. The check
 * is a pure function so it is unit-testable without a server or storage.
 */
import { int, list } from "@songmoney/shared";
import type { UploadAssetKind } from "@songmoney/contracts";

export interface UploadLimits {
  maxAudioBytes: number;
  maxArtworkBytes: number;
  allowedAudioTypes: string[];
  allowedArtworkTypes: string[];
}

export interface SuperUploadLimits {
  maxTracks: number;
  maxTotalBytes: number;
  maxTrackBytes: number;
  maxConcurrency: number;
}

/** Load single-upload limits from the environment (defaults mirror .env.example). */
export function loadUploadLimits(): UploadLimits {
  return {
    maxAudioBytes: int("UPLOAD_MAX_AUDIO_BYTES", 52_428_800),
    maxArtworkBytes: int("UPLOAD_MAX_ARTWORK_BYTES", 10_485_760),
    allowedAudioTypes: list("UPLOAD_ALLOWED_AUDIO_TYPES", [
      "audio/wav",
      "audio/x-wav",
      "audio/mpeg",
      "audio/flac",
      "audio/aac",
      "audio/mp4",
    ]),
    allowedArtworkTypes: list("UPLOAD_ALLOWED_ARTWORK_TYPES", ["image/jpeg", "image/png", "image/webp"]),
  };
}

/** Load bulk/super-upload limits from the environment. */
export function loadSuperUploadLimits(): SuperUploadLimits {
  return {
    maxTracks: int("SUPER_UPLOAD_MAX_TRACKS", 100),
    maxTotalBytes: int("SUPER_UPLOAD_MAX_TOTAL_BYTES", 2_147_483_648),
    maxTrackBytes: int("SUPER_UPLOAD_MAX_TRACK_BYTES", 52_428_800),
    maxConcurrency: int("SUPER_UPLOAD_MAX_CONCURRENCY", 4),
  };
}

export type UploadCheck = { valid: true } | { valid: false; reason: string; detail: string };

/**
 * Validate a single upload request against the limits for its kind. Pure: takes
 * the limits explicitly. `reason` is a stable machine code; `detail` is human.
 */
export function checkUpload(
  args: { kind: UploadAssetKind; contentType: string; sizeBytes: number },
  limits: UploadLimits,
): UploadCheck {
  const { kind, contentType, sizeBytes } = args;

  if (!Number.isInteger(sizeBytes) || sizeBytes < 1) {
    return { valid: false, reason: "invalid_size", detail: "size_bytes must be a positive integer" };
  }

  const allowed = kind === "master" ? limits.allowedAudioTypes : limits.allowedArtworkTypes;
  const maxBytes = kind === "master" ? limits.maxAudioBytes : limits.maxArtworkBytes;
  const normalizedType = contentType.split(";", 1)[0]!.trim().toLowerCase();

  if (!allowed.map((t) => t.toLowerCase()).includes(normalizedType)) {
    return {
      valid: false,
      reason: "unsupported_type",
      detail: `content_type "${normalizedType}" not allowed for ${kind}; allowed: ${allowed.join(", ")}`,
    };
  }

  if (sizeBytes > maxBytes) {
    return {
      valid: false,
      reason: "too_large",
      detail: `size ${sizeBytes} exceeds max ${maxBytes} bytes for ${kind}`,
    };
  }

  return { valid: true };
}
