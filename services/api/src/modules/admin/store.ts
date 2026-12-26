/**
 * Admin data access (SPEC §15 admin tooling). Typed wrapper over the Supabase
 * service-role client for moderation review + enforcement. Interface-first so
 * the service logic (unpublish/restore/suspend, report & takedown review) is
 * unit-tested with an in-memory fake (SPEC §23).
 *
 * ATOMICITY NOTE: enforcement actions mutate a target row AND append an
 * immutable `moderation_actions` audit row. The Supabase JS client cannot run a
 * multi-statement interactive transaction; the repo's pattern for true
 * atomicity is a Postgres function (see the token-ledger trigger in
 * 0001_init.sql). A `moderation_action(...)` RPC is listed in rootLevelNeeds.
 * Until it exists, the service performs the authoritative state change first,
 * then appends the audit, and logs loudly if the (near-never) audit append
 * fails so it can be reconciled — never silently dropping the record.
 */
import { AppError } from "@songmoney/shared";
import { db } from "../../db.js";

/** PostgREST reports a not-yet-migrated function as PGRST202 / "Could not find the function". */
function isMissingFunction(error: { code?: string; message?: string }): boolean {
  return error.code === "PGRST202" || /could not find the function/i.test(error.message ?? "");
}

export type ModerationActionKind =
  | "remove_song"
  | "unpublish"
  | "suspend_artist"
  | "block_user"
  | "approve_featured"
  | "restore"
  | "dismiss_report";

export interface SongRow {
  id: string;
  artist_id: string;
  title: string;
  status: string;
  published_at: string | null;
}

export interface ArtistRow {
  id: string;
  display_name: string;
  suspended: boolean;
}

export interface CampaignRow {
  id: string;
  artist_id: string;
  title: string;
  status: string;
  featured: boolean;
  /** Moderation takedown flag (migration 0010) — hidden from public reads when true. */
  moderation_hidden: boolean;
  starts_at: string;
  ends_at: string;
  created_at: string;
}

/** A featured-placement request row (SPEC §11 — artist asks, admin decides). */
export interface FeaturedRequestRow {
  id: string;
  campaign_id: string;
  artist_id: string;
  status: string;
  note: string | null;
  decision_note: string | null;
  requested_at: string;
  decided_at: string | null;
  decided_by: string | null;
}

export interface ReportRow {
  id: string;
  reporter_id: string;
  target_type: string;
  target_id: string;
  reason: string;
  details: string | null;
  status: string;
  created_at: string;
  updated_at: string;
}

export interface TakedownRow {
  id: string;
  song_id: string;
  claimant_name: string;
  claimant_email: string;
  claimant_organization: string | null;
  complaint_details: string;
  status: string;
  created_at: string;
  updated_at: string;
}

export interface ActionRow {
  id: string;
  actor_id: string;
  action: ModerationActionKind;
  target_type: string;
  target_id: string;
  report_id: string | null;
  notes: string | null;
  created_at: string;
}

export interface RecordActionInput {
  actor_id: string;
  action: ModerationActionKind;
  target_type: string;
  target_id: string;
  report_id?: string | null;
  notes?: string | null;
}

/** The atomic takedown verbs the `moderation_takedown` RPC (migration 0010) accepts. */
export type TakedownRpcAction =
  | "unpublish_song"
  | "remove_song"
  | "unpublish_campaign"
  | "restore";

/** Input to the atomic moderation-takedown RPC (state change + audit + report flip). */
export interface TakedownInput {
  actor_id: string;
  target_type: "song" | "campaign";
  target_id: string;
  rpc_action: TakedownRpcAction;
  report_id?: string | null;
  notes?: string | null;
}

/** The jsonb summary the `moderation_takedown` RPC returns. */
export interface TakedownResult {
  target_type: "song" | "campaign";
  target_id: string;
  action: string;
  moderation_action_id: string;
  report_actioned: boolean;
}

export interface Page<T> {
  items: T[];
  nextCursor: string | null;
}

export interface ListQuery {
  status?: string;
  limit: number;
  cursor?: string | undefined;
}

/** Data-access contract for the admin module. */
export interface AdminStore {
  // --- Songs ---
  getSong(songId: string): Promise<SongRow | null>;
  setSongStatus(songId: string, status: string, publishedAt: string | null): Promise<SongRow>;
  // --- Artists (accounts) ---
  getArtist(artistId: string): Promise<ArtistRow | null>;
  setArtistSuspended(artistId: string, suspended: boolean): Promise<ArtistRow>;
  // --- Campaigns ---
  listCampaigns(q: ListQuery): Promise<Page<CampaignRow>>;
  getCampaign(campaignId: string): Promise<CampaignRow | null>;
  setCampaignFeatured(campaignId: string, featured: boolean): Promise<CampaignRow>;
  // --- Featured-placement requests (admin decision — SPEC §11) ---
  /** One featured-placement request by id (null if none). */
  getFeaturedRequest(requestId: string): Promise<FeaturedRequestRow | null>;
  /** Decide a request: set status + decision note + decided_at/by. Returns the row. */
  decideFeaturedRequest(input: {
    request_id: string;
    status: "approved" | "rejected";
    decision_note: string | null;
    decided_by: string;
  }): Promise<FeaturedRequestRow>;
  // --- Reports ---
  listReports(q: ListQuery): Promise<Page<ReportRow>>;
  getReport(reportId: string): Promise<ReportRow | null>;
  setReportStatus(reportId: string, status: string): Promise<ReportRow>;
  // --- Takedowns ---
  listTakedowns(q: ListQuery): Promise<Page<TakedownRow>>;
  getTakedown(requestId: string): Promise<TakedownRow | null>;
  setTakedownStatus(requestId: string, status: string): Promise<TakedownRow>;
  // --- Profiles ---
  profileExists(userId: string): Promise<boolean>;
  // --- Audit ---
  recordAction(input: RecordActionInput): Promise<ActionRow>;
  listActions(q: ListQuery & { targetId?: string }): Promise<Page<ActionRow>>;
  /**
   * ATOMIC takedown via the `moderation_takedown` RPC (migration 0010): the
   * authoritative (un)publish/remove state change, the immutable
   * `moderation_actions` audit row, and an optional source-report status flip
   * all commit in ONE transaction. Replaces the two-statement "change then
   * audit" pattern for the compliance-critical takedown path (SPEC §15, §18).
   */
  moderationTakedown(input: TakedownInput): Promise<TakedownResult>;
}

function fail(context: string, error: { message: string } | null): never {
  throw AppError.internal(`admin store: ${context}`, error ? { db: error.message } : null);
}

// --- Keyset pagination over (created_at desc, id desc) -----------------------

interface Keyset {
  created_at: string;
  id: string;
}

function encodeCursor(k: Keyset): string {
  return Buffer.from(`${k.created_at}|${k.id}`, "utf8").toString("base64url");
}

function decodeCursor(cursor: string): Keyset {
  const decoded = Buffer.from(cursor, "base64url").toString("utf8");
  const sep = decoded.lastIndexOf("|");
  if (sep <= 0) throw AppError.badRequest("Invalid pagination cursor");
  return { created_at: decoded.slice(0, sep), id: decoded.slice(sep + 1) };
}

/**
 * Run a keyset-paginated select. Orders by `created_at desc, id desc` and
 * returns `limit` rows plus a `nextCursor` when more may exist. Rows must carry
 * `id` and `created_at`.
 */
async function keysetPage<T extends { id: string; created_at: string }>(
  table: string,
  columns: string,
  q: ListQuery & { targetId?: string },
): Promise<Page<T>> {
  let query = db()
    .from(table)
    .select(columns)
    .order("created_at", { ascending: false })
    .order("id", { ascending: false })
    .limit(q.limit + 1);

  if (q.status) query = query.eq("status", q.status);
  if (q.targetId) query = query.eq("target_id", q.targetId);
  if (q.cursor) {
    const k = decodeCursor(q.cursor);
    // (created_at, id) < (k.created_at, k.id) in descending order. The timestamp
    // is double-quoted because it contains PostgREST-reserved chars (`:`, `+`).
    const ts = `"${k.created_at}"`;
    query = query.or(`created_at.lt.${ts},and(created_at.eq.${ts},id.lt.${k.id})`);
  }

  const { data, error } = await query;
  if (error) fail(`list ${table}`, error);
  const rows = (data as unknown as T[]) ?? [];
  const hasMore = rows.length > q.limit;
  const items = hasMore ? rows.slice(0, q.limit) : rows;
  const last = items[items.length - 1];
  const nextCursor = hasMore && last ? encodeCursor({ created_at: last.created_at, id: last.id }) : null;
  return { items, nextCursor };
}

const SONG_COLS = "id, artist_id, title, status, published_at";
const ARTIST_COLS = "id, display_name, suspended";
const CAMPAIGN_COLS =
  "id, artist_id, title, status, featured, moderation_hidden, starts_at, ends_at, created_at";
const FEATURED_REQUEST_COLS =
  "id, campaign_id, artist_id, status, note, decision_note, requested_at, decided_at, decided_by";
const REPORT_COLS = "id, reporter_id, target_type, target_id, reason, details, status, created_at, updated_at";
const TAKEDOWN_COLS =
  "id, song_id, claimant_name, claimant_email, claimant_organization, complaint_details, status, created_at, updated_at";
const ACTION_COLS = "id, actor_id, action, target_type, target_id, report_id, notes, created_at";

/** Supabase-backed implementation used at runtime. */
export function supabaseAdminStore(): AdminStore {
  return {
    async getSong(songId) {
      const { data, error } = await db().from("songs").select(SONG_COLS).eq("id", songId).maybeSingle();
      if (error) fail("getSong", error);
      return (data as SongRow | null) ?? null;
    },

    async setSongStatus(songId, status, publishedAt) {
      const { data, error } = await db()
        .from("songs")
        .update({ status, published_at: publishedAt })
        .eq("id", songId)
        .select(SONG_COLS)
        .single();
      if (error || !data) fail("setSongStatus", error);
      return data as SongRow;
    },

    async getArtist(artistId) {
      const { data, error } = await db()
        .from("artist_profiles")
        .select(ARTIST_COLS)
        .eq("id", artistId)
        .maybeSingle();
      if (error) fail("getArtist", error);
      return (data as ArtistRow | null) ?? null;
    },

    async setArtistSuspended(artistId, suspended) {
      const { data, error } = await db()
        .from("artist_profiles")
        .update({ suspended })
        .eq("id", artistId)
        .select(ARTIST_COLS)
        .single();
      if (error || !data) fail("setArtistSuspended", error);
      return data as ArtistRow;
    },

    async listCampaigns(q) {
      return keysetPage<CampaignRow>("campaigns", CAMPAIGN_COLS, q);
    },

    async getCampaign(campaignId) {
      const { data, error } = await db()
        .from("campaigns")
        .select(CAMPAIGN_COLS)
        .eq("id", campaignId)
        .maybeSingle();
      if (error) fail("getCampaign", error);
      return (data as CampaignRow | null) ?? null;
    },

    async setCampaignFeatured(campaignId, featured) {
      const { data, error } = await db()
        .from("campaigns")
        .update({ featured })
        .eq("id", campaignId)
        .select(CAMPAIGN_COLS)
        .single();
      if (error || !data) fail("setCampaignFeatured", error);
      return data as CampaignRow;
    },

    async getFeaturedRequest(requestId) {
      const { data, error } = await db()
        .from("featured_placement_requests")
        .select(FEATURED_REQUEST_COLS)
        .eq("id", requestId)
        .maybeSingle();
      if (error) fail("getFeaturedRequest", error);
      return (data as FeaturedRequestRow | null) ?? null;
    },

    async decideFeaturedRequest(input) {
      const { data, error } = await db()
        .from("featured_placement_requests")
        .update({
          status: input.status,
          decision_note: input.decision_note,
          decided_at: new Date().toISOString(),
          decided_by: input.decided_by,
        })
        .eq("id", input.request_id)
        .select(FEATURED_REQUEST_COLS)
        .single();
      if (error || !data) fail("decideFeaturedRequest", error);
      return data as FeaturedRequestRow;
    },

    async listReports(q) {
      return keysetPage<ReportRow>("reports", REPORT_COLS, q);
    },

    async getReport(reportId) {
      const { data, error } = await db()
        .from("reports")
        .select(REPORT_COLS)
        .eq("id", reportId)
        .maybeSingle();
      if (error) fail("getReport", error);
      return (data as ReportRow | null) ?? null;
    },

    async setReportStatus(reportId, status) {
      const { data, error } = await db()
        .from("reports")
        .update({ status })
        .eq("id", reportId)
        .select(REPORT_COLS)
        .single();
      if (error || !data) fail("setReportStatus", error);
      return data as ReportRow;
    },

    async listTakedowns(q) {
      return keysetPage<TakedownRow>("copyright_requests", TAKEDOWN_COLS, q);
    },

    async getTakedown(requestId) {
      const { data, error } = await db()
        .from("copyright_requests")
        .select(TAKEDOWN_COLS)
        .eq("id", requestId)
        .maybeSingle();
      if (error) fail("getTakedown", error);
      return (data as TakedownRow | null) ?? null;
    },

    async setTakedownStatus(requestId, status) {
      const { data, error } = await db()
        .from("copyright_requests")
        .update({ status })
        .eq("id", requestId)
        .select(TAKEDOWN_COLS)
        .single();
      if (error || !data) fail("setTakedownStatus", error);
      return data as TakedownRow;
    },

    async profileExists(userId) {
      const { data, error } = await db().from("profiles").select("id").eq("id", userId).maybeSingle();
      if (error) fail("profileExists", error);
      return data !== null;
    },

    async recordAction(input) {
      const { data, error } = await db()
        .from("moderation_actions")
        .insert({
          actor_id: input.actor_id,
          action: input.action,
          target_type: input.target_type,
          target_id: input.target_id,
          report_id: input.report_id ?? null,
          notes: input.notes ?? null,
        })
        .select(ACTION_COLS)
        .single();
      if (error || !data) fail("recordAction", error);
      return data as ActionRow;
    },

    async listActions(q) {
      return keysetPage<ActionRow>("moderation_actions", ACTION_COLS, q);
    },

    async moderationTakedown(input) {
      const { data, error } = await db().rpc("moderation_takedown", {
        p_actor_id: input.actor_id,
        p_target_type: input.target_type,
        p_target_id: input.target_id,
        p_action: input.rpc_action,
        p_report_id: input.report_id ?? null,
        p_notes: input.notes ?? null,
      });
      if (error) {
        if (isMissingFunction(error)) {
          throw AppError.internal(
            "admin.moderationTakedown: the moderation_takedown RPC (migration 0010) has not been applied",
          );
        }
        // The RPC raises `% % not found for takedown` on an unknown target.
        if (/not found for takedown/i.test(error.message ?? "")) {
          throw AppError.notFound(`${input.target_type} not found: ${input.target_id}`);
        }
        fail("moderationTakedown", error);
      }
      if (!data) fail("moderationTakedown returned no row", null);
      return data as unknown as TakedownResult;
    },
  };
}
