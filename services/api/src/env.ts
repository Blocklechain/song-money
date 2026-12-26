/**
 * API service configuration — loaded once from the environment at boot.
 * Uses the typed readers from @songmoney/shared so missing required config
 * fails loud and early (SPEC §17: env-based config).
 */
import {
  requireStr,
  str,
  int,
  list,
  enumStr,
  optionalStr,
  type LogLevel,
} from "@songmoney/shared";

export interface ApiConfig {
  nodeEnv: string;
  logLevel: LogLevel;
  host: string;
  port: number;
  baseUrl: string;
  corsOrigins: string[];
  supabase: {
    url: string;
    anonKey: string;
    serviceRoleKey: string;
  };
  r2: {
    // R2 credentials are OPTIONAL so the API boots without them: the storage
    // layer falls back to a clearly-labelled local-fs dev adapter when they are
    // absent (SPEC §24). They are required only to talk to real R2.
    accountId: string | undefined;
    accessKeyId: string | undefined;
    secretAccessKey: string | undefined;
    endpoint: string | undefined;
    bucket: string;
    publicBaseUrl: string | undefined;
    presignTtlSeconds: number;
  };
  uploads: {
    maxAudioBytes: number;
    maxArtworkBytes: number;
    allowedAudioTypes: string[];
    allowedArtworkTypes: string[];
  };
  superUpload: {
    maxTracks: number;
    maxTotalBytes: number;
    maxTrackBytes: number;
    maxConcurrency: number;
  };
}

export function loadConfig(): ApiConfig {
  return {
    nodeEnv: str("NODE_ENV", "development"),
    logLevel: enumStr<LogLevel>("LOG_LEVEL", ["debug", "info", "warn", "error"], "info"),
    host: str("API_HOST", "0.0.0.0"),
    port: int("API_PORT", 8787),
    baseUrl: str("API_BASE_URL", "http://localhost:8787"),
    corsOrigins: list("API_CORS_ORIGINS", ["http://localhost:3000", "http://localhost:3001"]),
    supabase: {
      url: requireStr("SUPABASE_URL"),
      anonKey: requireStr("SUPABASE_ANON_KEY"),
      serviceRoleKey: requireStr("SUPABASE_SERVICE_ROLE_KEY"),
    },
    r2: {
      accountId: optionalStr("R2_ACCOUNT_ID"),
      accessKeyId: optionalStr("R2_ACCESS_KEY_ID"),
      secretAccessKey: optionalStr("R2_SECRET_ACCESS_KEY"),
      endpoint: optionalStr("R2_ENDPOINT"),
      // Bucket keeps a dev default so the local-fs adapter has a stable name.
      bucket: str("R2_BUCKET", "songmoney-rhythm-dev"),
      publicBaseUrl: optionalStr("R2_PUBLIC_BASE_URL"),
      presignTtlSeconds: int("R2_PRESIGN_TTL_SECONDS", 900),
    },
    uploads: {
      maxAudioBytes: int("UPLOAD_MAX_AUDIO_BYTES", 52_428_800),
      maxArtworkBytes: int("UPLOAD_MAX_ARTWORK_BYTES", 10_485_760),
      allowedAudioTypes: list("UPLOAD_ALLOWED_AUDIO_TYPES", [
        "audio/wav",
        "audio/x-wav",
        "audio/mpeg",
        "audio/flac",
      ]),
      allowedArtworkTypes: list("UPLOAD_ALLOWED_ARTWORK_TYPES", ["image/jpeg", "image/png", "image/webp"]),
    },
    superUpload: {
      maxTracks: int("SUPER_UPLOAD_MAX_TRACKS", 100),
      maxTotalBytes: int("SUPER_UPLOAD_MAX_TOTAL_BYTES", 2_147_483_648),
      maxTrackBytes: int("SUPER_UPLOAD_MAX_TRACK_BYTES", 52_428_800),
      maxConcurrency: int("SUPER_UPLOAD_MAX_CONCURRENCY", 4),
    },
  };
}
