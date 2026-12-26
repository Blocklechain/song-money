/**
 * Rights / eligibility data access (SPEC §15, §18 step 13). Reads the signals
 * that decide whether a song may advance to publication: song state, artist
 * suspension, active copyright claims, and actioned reports. Interface-first so
 * `checkModerationEligibility` is unit-testable with an in-memory fake.
 */
import { AppError } from "@songmoney/shared";
import { db } from "../../db.js";

/** Minimal song facts needed for the eligibility decision. */
export interface SongFacts {
  id: string;
  artist_id: string;
  status: string;
}

/** Data-access contract for the rights/eligibility checks. */
export interface EligibilityStore {
  /** The song's id/artist/status, or null when the song does not exist. */
  getSong(songId: string): Promise<SongFacts | null>;
  /** Is the owning artist currently suspended by moderation? */
  isArtistSuspended(artistId: string): Promise<boolean>;
  /** Is there an unresolved (open/under_review) or upheld (actioned) copyright claim? */
  hasActiveCopyrightClaim(songId: string): Promise<boolean>;
  /** Is there a report against this song that an admin has actioned? */
  hasActionedReport(songId: string): Promise<boolean>;
}

function fail(context: string, error: { message: string } | null): never {
  throw AppError.internal(`rights store: ${context}`, error ? { db: error.message } : null);
}

/** Supabase-backed implementation used at runtime. */
export function supabaseEligibilityStore(): EligibilityStore {
  return {
    async getSong(songId) {
      const { data, error } = await db()
        .from("songs")
        .select("id, artist_id, status")
        .eq("id", songId)
        .maybeSingle();
      if (error) fail("getSong", error);
      return (data as SongFacts | null) ?? null;
    },

    async isArtistSuspended(artistId) {
      const { data, error } = await db()
        .from("artist_profiles")
        .select("suspended")
        .eq("id", artistId)
        .maybeSingle();
      if (error) fail("isArtistSuspended", error);
      return Boolean((data as { suspended?: boolean } | null)?.suspended);
    },

    async hasActiveCopyrightClaim(songId) {
      const { data, error } = await db()
        .from("copyright_requests")
        .select("id")
        .eq("song_id", songId)
        .in("status", ["open", "under_review", "actioned"])
        .limit(1)
        .maybeSingle();
      if (error) fail("hasActiveCopyrightClaim", error);
      return data !== null;
    },

    async hasActionedReport(songId) {
      const { data, error } = await db()
        .from("reports")
        .select("id")
        .eq("target_type", "song")
        .eq("target_id", songId)
        .eq("status", "actioned")
        .limit(1)
        .maybeSingle();
      if (error) fail("hasActionedReport", error);
      return data !== null;
    },
  };
}
