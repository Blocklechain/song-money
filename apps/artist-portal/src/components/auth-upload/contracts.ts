/**
 * Portal-local response schemas for endpoints whose DTOs are NOT yet exported
 * from `@songmoney/contracts` (the passkey/account ceremonies live in
 * `services/api/.../auth/dto.ts`, and the artist song-read shapes live in
 * `services/api/.../songs/dto.ts`). They are mirrored here — not re-invented —
 * composing the SAME contract enums (`SongStatus`, `Difficulty`,
 * `VisualizerMode`/`Intensity`/`Palette`, `ProcessingState`) without
 * redefining any of them, so the portal still validates every response against
 * a schema (SPEC §16: show real server state or an honest error).
 *
 * rootLevelNeed: promote these shapes into `@songmoney/contracts` (passkey +
 * song-read DTOs) so the portal, game and API import one definition. Until the
 * contracts package is next edited they live here to avoid editing a package
 * this agent does not own. See docs/PHASE6_SEAMS.md.
 */
import { z } from "zod";
import {
  Difficulty,
  IsoTimestamp,
  ProcessingState,
  SongStatus,
  Uuid,
  VisualizerIntensity,
  VisualizerMode,
  VisualizerPalette,
} from "@songmoney/contracts";

// ─── Auth ceremonies (mirror services/api/.../auth/dto.ts) ───────────────────

/** POST /auth/recover · /auth/verify-email/resend */
export const AuthActionAck = z.object({
  ok: z.literal(true),
  dev_action_link: z.string().nullable().default(null),
});
export type AuthActionAck = z.infer<typeof AuthActionAck>;

/** DELETE /auth/me */
export const AccountDeletionResponse = z.object({
  deleted: z.literal(true),
  user_id: Uuid,
});
export type AccountDeletionResponse = z.infer<typeof AccountDeletionResponse>;

/** POST /auth/passkeys/{register,authenticate}/options */
export const WebAuthnOptionsResponse = z.object({
  ceremony_id: Uuid,
  options: z.record(z.unknown()),
});
export type WebAuthnOptionsResponse = z.infer<typeof WebAuthnOptionsResponse>;

/** A registered passkey as shown to its owner (never includes the public key). */
export const PasskeySummary = z.object({
  credential_id: z.string(),
  label: z.string().nullable(),
  device_type: z.string(),
  backed_up: z.boolean(),
  created_at: z.string(),
  last_used_at: z.string().nullable(),
});
export type PasskeySummary = z.infer<typeof PasskeySummary>;

/** GET /auth/passkeys */
export const PasskeyListResponse = z.object({
  passkeys: z.array(PasskeySummary),
});
export type PasskeyListResponse = z.infer<typeof PasskeyListResponse>;

/** POST /auth/passkeys/register/verify */
export const PasskeyRegistrationVerifyResponse = z.object({
  verified: z.literal(true),
  passkey: PasskeySummary,
});
export type PasskeyRegistrationVerifyResponse = z.infer<typeof PasskeyRegistrationVerifyResponse>;

/** DELETE /auth/passkeys/:credentialId */
export const PasskeyDeleteResponse = z.object({ deleted: z.literal(true) });
export type PasskeyDeleteResponse = z.infer<typeof PasskeyDeleteResponse>;

// ─── Artist song reads (mirror services/api/.../songs/dto.ts) ────────────────

export const SongChartSummary = z.object({
  chart_id: Uuid,
  difficulty: Difficulty,
  chart_version: z.number().int().min(1),
  note_count: z.number().int().min(0),
  max_score: z.number().int().min(0),
  content_hash: z.string(),
});
export type SongChartSummary = z.infer<typeof SongChartSummary>;

/** One row in GET /songs. */
export const SongSummary = z.object({
  song_id: Uuid,
  title: z.string(),
  genre: z.string().nullable(),
  status: SongStatus,
  duration_ms: z.number().int().nullable(),
  visualizer_mode: VisualizerMode,
  visualizer_intensity: VisualizerIntensity,
  published_at: IsoTimestamp.nullable(),
  created_at: IsoTimestamp,
  updated_at: IsoTimestamp,
});
export type SongSummary = z.infer<typeof SongSummary>;

/** GET /songs */
export const ListSongsResponse = z.object({
  items: z.array(SongSummary),
  nextCursor: z.string().nullable(),
});
export type ListSongsResponse = z.infer<typeof ListSongsResponse>;

export const SongProcessingSnapshot = z.object({
  job_id: Uuid,
  state: ProcessingState,
  step: z.number().int().min(1).max(15).nullable(),
  attempts: z.number().int().min(0),
  retry_eligible: z.boolean(),
  updated_at: IsoTimestamp,
});
export type SongProcessingSnapshot = z.infer<typeof SongProcessingSnapshot>;

/** GET /songs/:id */
export const SongDetail = SongSummary.extend({
  visualizer_palette: VisualizerPalette,
  content_hash: z.string().nullable(),
  artwork_url: z.string().nullable(),
  charts: z.array(SongChartSummary),
  external_links: z.array(
    z.object({
      provider: z.string(),
      kind: z.string(),
      url: z.string(),
      resource_id: z.string().nullable(),
      enriched: z.boolean(),
    }),
  ),
  processing: SongProcessingSnapshot.nullable(),
});
export type SongDetail = z.infer<typeof SongDetail>;

export const SongDetailResponse = z.object({ song: SongDetail });
export type SongDetailResponse = z.infer<typeof SongDetailResponse>;
