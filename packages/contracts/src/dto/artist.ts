/**
 * Artist profile DTOs (SPEC §2B, §14). An artist profile augments the single
 * account; creating one flips `is_artist` on the user. Includes the artist's
 * public discovery links (SPEC §13).
 */
import { z } from "zod";
import { Uuid, IsoTimestamp } from "../common.js";
import { ExternalLink, ExternalLinkInput } from "../external-links.js";

const DisplayName = z.string().min(1).max(60);
const Bio = z.string().max(1000);

/** POST /artist/profile — create (idempotent-ish: errors if one exists). */
export const CreateArtistProfileRequest = z.object({
  display_name: DisplayName,
  bio: Bio.optional(),
  /** Public discovery links (validated server-side; SPEC §13). */
  external_links: z.array(ExternalLinkInput).max(10).optional(),
});
export type CreateArtistProfileRequest = z.infer<typeof CreateArtistProfileRequest>;

/** PATCH /artist/profile — partial update. */
export const UpdateArtistProfileRequest = z.object({
  display_name: DisplayName.optional(),
  bio: Bio.optional(),
  external_links: z.array(ExternalLinkInput).max(10).optional(),
});
export type UpdateArtistProfileRequest = z.infer<typeof UpdateArtistProfileRequest>;

/** The artist profile as returned by GET/POST/PATCH /artist/profile. */
export const ArtistProfile = z.object({
  artist_id: Uuid,
  user_id: Uuid,
  display_name: DisplayName,
  bio: Bio.nullable(),
  external_links: z.array(ExternalLink),
  /** Moderation state (SPEC §15). */
  suspended: z.boolean(),
  created_at: IsoTimestamp,
  updated_at: IsoTimestamp,
});
export type ArtistProfile = z.infer<typeof ArtistProfile>;

export const ArtistProfileResponse = z.object({
  profile: ArtistProfile,
});
export type ArtistProfileResponse = z.infer<typeof ArtistProfileResponse>;
