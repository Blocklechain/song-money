/**
 * Moderation data access (SPEC §15). Thin, typed wrapper over the Supabase
 * service-role client for the user-facing moderation surface: content reports,
 * copyright-takedown intake, and user-to-user blocking.
 *
 * The handlers depend on the `ModerationStore` INTERFACE, not the Supabase
 * client directly, so the service logic is unit-testable with an in-memory fake
 * (see `service.test.ts`) without a live database (SPEC §23, §24 — a working
 * local dev path; development adapters are clearly labeled, never silent mocks).
 */
import { AppError } from "@songmoney/shared";
import type { ReportReason, ReportTargetType, ModerationStatus } from "@songmoney/contracts";
import { db } from "../../db.js";

/** A row in `public.reports`. */
export interface ReportRow {
  id: string;
  reporter_id: string;
  target_type: ReportTargetType;
  target_id: string;
  reason: ReportReason;
  details: string | null;
  status: ModerationStatus;
  created_at: string;
}

/** A row in `public.copyright_requests`. */
export interface TakedownRow {
  id: string;
  song_id: string;
  status: ModerationStatus;
  created_at: string;
}

/** A row in `public.user_blocks` (see ROOT NEED — migration pending). */
export interface BlockRow {
  id: string;
  blocker_id: string;
  blocked_id: string;
  created_at: string;
}

/** Input to insert a report (reporter asserted server-side, never trusted from the body). */
export interface InsertReportInput {
  reporter_id: string;
  target_type: ReportTargetType;
  target_id: string;
  reason: ReportReason;
  details: string | null;
}

/** Input to insert a copyright takedown request. */
export interface InsertTakedownInput {
  song_id: string;
  claimant_name: string;
  claimant_email: string;
  claimant_organization: string | null;
  complaint_details: string;
  sworn_statement: true;
}

/**
 * Data-access contract for the moderation module. Implemented by the Supabase
 * adapter below and by in-memory fakes in tests.
 */
export interface ModerationStore {
  /** Does the reportable target row actually exist? (reject junk target ids). */
  targetExists(type: ReportTargetType, id: string): Promise<boolean>;
  /** Does a profile (account) with this id exist? */
  profileExists(userId: string): Promise<boolean>;
  /** Does a song with this id exist? */
  songExists(songId: string): Promise<boolean>;
  /**
   * An already-open report by the same reporter for the same target + reason,
   * if any (dedupe: a user hammering "report" must not create N open rows).
   */
  findOpenReport(
    reporterId: string,
    type: ReportTargetType,
    id: string,
    reason: ReportReason,
  ): Promise<ReportRow | null>;
  insertReport(input: InsertReportInput): Promise<ReportRow>;
  insertTakedown(input: InsertTakedownInput): Promise<TakedownRow>;
  /** Idempotent: inserts the block, or returns the existing one unchanged. */
  upsertBlock(blockerId: string, blockedId: string): Promise<BlockRow>;
  /** Returns true if a block row was removed, false if none existed. */
  deleteBlock(blockerId: string, blockedId: string): Promise<boolean>;
  listBlocks(blockerId: string): Promise<BlockRow[]>;
  /**
   * User ids this user has blocked (one-directional). Used by artist/catalog
   * reads to hide a blocked artist's content from the viewer (SPEC §15).
   */
  listBlockedByUser(blockerId: string): Promise<string[]>;
  /**
   * User ids in a block relationship with this user in EITHER direction
   * (`userId` blocked them, or they blocked `userId`). Used by social /
   * leaderboard reads where blocking hides both parties from each other.
   */
  listBlockRelations(userId: string): Promise<string[]>;
}

/** Map a reportable target type to the Postgres table that holds its rows. */
const TARGET_TABLE: Record<ReportTargetType, string> = {
  song: "songs",
  artist: "artist_profiles",
  campaign: "campaigns",
};

function fail(context: string, error: { message: string } | null): never {
  throw AppError.internal(`moderation store: ${context}`, error ? { db: error.message } : null);
}

/** Supabase-backed implementation used at runtime. */
export function supabaseModerationStore(): ModerationStore {
  return {
    async targetExists(type, id) {
      const { data, error } = await db().from(TARGET_TABLE[type]).select("id").eq("id", id).maybeSingle();
      if (error) fail("targetExists", error);
      return data !== null;
    },

    async profileExists(userId) {
      const { data, error } = await db().from("profiles").select("id").eq("id", userId).maybeSingle();
      if (error) fail("profileExists", error);
      return data !== null;
    },

    async songExists(songId) {
      const { data, error } = await db().from("songs").select("id").eq("id", songId).maybeSingle();
      if (error) fail("songExists", error);
      return data !== null;
    },

    async findOpenReport(reporterId, type, id, reason) {
      const { data, error } = await db()
        .from("reports")
        .select("*")
        .eq("reporter_id", reporterId)
        .eq("target_type", type)
        .eq("target_id", id)
        .eq("reason", reason)
        .in("status", ["open", "under_review"])
        .order("created_at", { ascending: false })
        .limit(1)
        .maybeSingle();
      if (error) fail("findOpenReport", error);
      return (data as ReportRow | null) ?? null;
    },

    async insertReport(input) {
      const { data, error } = await db()
        .from("reports")
        .insert({
          reporter_id: input.reporter_id,
          target_type: input.target_type,
          target_id: input.target_id,
          reason: input.reason,
          details: input.details,
          status: "open",
        })
        .select("*")
        .single();
      if (error || !data) fail("insertReport", error);
      return data as ReportRow;
    },

    async insertTakedown(input) {
      const { data, error } = await db()
        .from("copyright_requests")
        .insert({
          song_id: input.song_id,
          claimant_name: input.claimant_name,
          claimant_email: input.claimant_email,
          claimant_organization: input.claimant_organization,
          complaint_details: input.complaint_details,
          sworn_statement: input.sworn_statement,
          status: "open",
        })
        .select("id, song_id, status, created_at")
        .single();
      if (error || !data) fail("insertTakedown", error);
      return data as TakedownRow;
    },

    async upsertBlock(blockerId, blockedId) {
      // ON CONFLICT (blocker_id, blocked_id) DO NOTHING, then read back.
      const { error: upErr } = await db()
        .from("user_blocks")
        .upsert(
          { blocker_id: blockerId, blocked_id: blockedId },
          { onConflict: "blocker_id,blocked_id", ignoreDuplicates: true },
        );
      if (upErr) fail("upsertBlock", upErr);
      const { data, error } = await db()
        .from("user_blocks")
        .select("*")
        .eq("blocker_id", blockerId)
        .eq("blocked_id", blockedId)
        .single();
      if (error || !data) fail("upsertBlock read-back", error);
      return data as BlockRow;
    },

    async deleteBlock(blockerId, blockedId) {
      const { data, error } = await db()
        .from("user_blocks")
        .delete()
        .eq("blocker_id", blockerId)
        .eq("blocked_id", blockedId)
        .select("id");
      if (error) fail("deleteBlock", error);
      return Array.isArray(data) && data.length > 0;
    },

    async listBlocks(blockerId) {
      const { data, error } = await db()
        .from("user_blocks")
        .select("*")
        .eq("blocker_id", blockerId)
        .order("created_at", { ascending: false });
      if (error) fail("listBlocks", error);
      return (data as BlockRow[] | null) ?? [];
    },

    async listBlockedByUser(blockerId) {
      const { data, error } = await db()
        .from("user_blocks")
        .select("blocked_id")
        .eq("blocker_id", blockerId);
      if (error) fail("listBlockedByUser", error);
      return ((data as { blocked_id: string }[] | null) ?? []).map((r) => r.blocked_id);
    },

    async listBlockRelations(userId) {
      const { data, error } = await db()
        .from("user_blocks")
        .select("blocker_id, blocked_id")
        .or(`blocker_id.eq.${userId},blocked_id.eq.${userId}`);
      if (error) fail("listBlockRelations", error);
      const rows = (data as { blocker_id: string; blocked_id: string }[] | null) ?? [];
      const others = new Set<string>();
      for (const r of rows) others.add(r.blocker_id === userId ? r.blocked_id : r.blocker_id);
      return [...others];
    },
  };
}
