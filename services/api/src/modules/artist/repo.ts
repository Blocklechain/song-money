/**
 * Artist-profile persistence + ownership helpers (SPEC §2B, §14). One artist
 * profile per account; creating one flips `profiles.is_artist` true. The API
 * runs service-role (bypasses RLS) so ownership is asserted here in code.
 */
import { AppError } from "@songmoney/shared";
import type { ArtistProfile } from "@songmoney/contracts";
import { db } from "../../db.js";
import { fetchLinks } from "../external-links/repo.js";

export interface ArtistRow {
  id: string;
  user_id: string;
  display_name: string;
  bio: string | null;
  suspended: boolean;
  created_at: string;
  updated_at: string;
}

/** The artist profile for a user, or null if they have none. */
export async function getArtistByUserId(userId: string): Promise<ArtistRow | null> {
  const { data, error } = await db()
    .from("artist_profiles")
    .select("id, user_id, display_name, bio, suspended, created_at, updated_at")
    .eq("user_id", userId)
    .maybeSingle();
  if (error) throw AppError.internal(`artist_profiles read failed: ${error.message}`);
  return (data as ArtistRow | null) ?? null;
}

/** Require the caller to be an artist, returning their profile row. */
export async function requireArtistForUser(userId: string): Promise<ArtistRow> {
  const artist = await getArtistByUserId(userId);
  if (!artist) {
    throw AppError.forbidden("An artist profile is required for this action");
  }
  if (artist.suspended) {
    throw AppError.forbidden("This artist account is suspended");
  }
  return artist;
}

/** Compose the API DTO for an artist profile (includes its public links). */
export async function toArtistProfileDto(row: ArtistRow): Promise<ArtistProfile> {
  const external_links = await fetchLinks("artist", row.id);
  return {
    artist_id: row.id,
    user_id: row.user_id,
    display_name: row.display_name,
    bio: row.bio,
    external_links,
    suspended: row.suspended,
    created_at: row.created_at,
    updated_at: row.updated_at,
  };
}

/** Ensure a `profiles` row exists for the user (signup owns creating it). */
export async function assertProfileExists(userId: string): Promise<void> {
  const { data, error } = await db().from("profiles").select("id").eq("id", userId).maybeSingle();
  if (error) throw AppError.internal(`profiles read failed: ${error.message}`);
  if (!data) {
    throw AppError.conflict("No profile for this account — complete signup before creating an artist profile");
  }
}
