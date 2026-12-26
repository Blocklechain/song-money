/**
 * Reports data access (Phase-7, SPEC §15). Thin, typed wrapper over the Supabase
 * service-role client for the broader user-facing content-reporting surface that
 * adds `user` targets on top of the Phase-1 `/moderation/reports` endpoint.
 *
 * Interface-first (`ReportsStore`) so the service logic is unit-tested with an
 * in-memory fake and no live database (SPEC §23, §24 — a working local dev path;
 * every dev adapter is clearly labelled, never a silent mock). The Supabase
 * adapter mirrors `modules/moderation/store.ts` and relies on migration 0010's
 * `reports.target_type` extension (adds `user`).
 */
import { AppError } from "@songmoney/shared";
import type { ReportKind, ReportReason, ReportStatus } from "@songmoney/contracts";
import { db } from "../../db.js";

/** A row in `public.reports` (Phase-7 shape: target_type may be `user`). */
export interface ReportRow {
  id: string;
  reporter_id: string;
  target_type: ReportKind;
  target_id: string;
  reason: ReportReason;
  details: string | null;
  status: ReportStatus;
  created_at: string;
}

/** Fields inserted for a new report (reporter asserted server-side). */
export interface InsertReportInput {
  reporter_id: string;
  target_type: ReportKind;
  target_id: string;
  reason: ReportReason;
  details: string | null;
}

export interface ReportsStore {
  /** Does the reportable target (song/campaign/artist/user) actually exist? */
  targetExists(kind: ReportKind, id: string): Promise<boolean>;
  /** An already-open report by this reporter for the same target+reason, if any. */
  findOpenReport(
    reporterId: string,
    kind: ReportKind,
    id: string,
    reason: ReportReason,
  ): Promise<ReportRow | null>;
  insertReport(input: InsertReportInput): Promise<ReportRow>;
  /** The caller's own reports, newest first. */
  listByReporter(reporterId: string): Promise<ReportRow[]>;
}

/**
 * Map a reportable target kind to the Postgres table that holds its rows. A
 * `user` report targets a `profiles` row (harassment / impersonation); `artist`
 * targets an `artist_profiles` row (the same mapping the moderation module uses).
 */
const TARGET_TABLE: Record<ReportKind, string> = {
  song: "songs",
  artist: "artist_profiles",
  campaign: "campaigns",
  user: "profiles",
};

const REPORT_COLS = "id, reporter_id, target_type, target_id, reason, details, status, created_at";

function fail(context: string, error: { message: string } | null): never {
  throw AppError.internal(`reports store: ${context}`, error ? { db: error.message } : null);
}

/** Supabase-backed implementation used at runtime. */
export function supabaseReportsStore(): ReportsStore {
  return {
    async targetExists(kind, id) {
      const { data, error } = await db().from(TARGET_TABLE[kind]).select("id").eq("id", id).maybeSingle();
      if (error) fail("targetExists", error);
      return data !== null;
    },

    async findOpenReport(reporterId, kind, id, reason) {
      const { data, error } = await db()
        .from("reports")
        .select(REPORT_COLS)
        .eq("reporter_id", reporterId)
        .eq("target_type", kind)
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
        .select(REPORT_COLS)
        .single();
      if (error || !data) fail("insertReport", error);
      return data as ReportRow;
    },

    async listByReporter(reporterId) {
      const { data, error } = await db()
        .from("reports")
        .select(REPORT_COLS)
        .eq("reporter_id", reporterId)
        .order("created_at", { ascending: false });
      if (error) fail("listByReporter", error);
      return (data as ReportRow[] | null) ?? [];
    },
  };
}
