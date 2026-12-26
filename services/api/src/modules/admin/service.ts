/**
 * Admin service logic (SPEC §15 admin tooling). Pure functions over `AdminStore`
 * so every enforcement rule is unit-tested with an in-memory fake (SPEC §23 —
 * admin-only enforcement, unpublish + restore). Each enforcement action makes
 * the authoritative state change and appends an immutable `moderation_actions`
 * audit row (see the ATOMICITY NOTE in store.ts).
 */
import { AppError } from "@songmoney/shared";
import type { FeaturedPlacementDecisionInput, ReportDecision, TakedownAction } from "@songmoney/contracts";
import type {
  AdminStore,
  SongRow,
  ArtistRow,
  CampaignRow,
  FeaturedRequestRow,
  ReportRow,
  TakedownRow,
  ActionRow,
  Page,
  ListQuery,
  RecordActionInput,
  TakedownResult,
  TakedownRpcAction,
} from "./store.js";
import { logger } from "../../logger.js";

/** Song statuses an admin may set via moderation. */
type RemovalStatus = "removed" | "unpublished";

/**
 * Perform the audit append after an authoritative state change. If the append
 * fails (near-never; append-only table) we log at error level with full context
 * for manual reconciliation rather than silently dropping the compliance record.
 * The state change already succeeded, so we do not throw and leave the caller
 * believing it failed.
 */
async function audit(store: AdminStore, input: RecordActionInput): Promise<ActionRow | null> {
  try {
    return await store.recordAction(input);
  } catch (e) {
    logger().error("admin.audit append FAILED — reconcile manually", {
      action: input.action,
      actorId: input.actor_id,
      targetType: input.target_type,
      targetId: input.target_id,
      error: e instanceof Error ? e.message : String(e),
    });
    return null;
  }
}

function requireSong(song: SongRow | null, songId: string): SongRow {
  if (!song) throw AppError.notFound(`Song not found: ${songId}`);
  return song;
}

function requireArtist(artist: ArtistRow | null, artistId: string): ArtistRow {
  if (!artist) throw AppError.notFound(`Artist not found: ${artistId}`);
  return artist;
}

// --- Songs: remove / unpublish / restore ------------------------------------

/**
 * Remove or unpublish a song (SPEC §15). `removed` is a hard takedown;
 * `unpublished` hides it from the catalog but keeps it recoverable. Both clear
 * `published_at`. Idempotent per target status.
 */
export async function setSongRemoval(
  store: AdminStore,
  actorId: string,
  songId: string,
  status: RemovalStatus,
  notes?: string,
): Promise<{ song: SongRow; action: ActionRow | null }> {
  requireSong(await store.getSong(songId), songId);
  const song = await store.setSongStatus(songId, status, null);
  const action = await audit(store, {
    actor_id: actorId,
    action: status === "removed" ? "remove_song" : "unpublish",
    target_type: "song",
    target_id: songId,
    notes: notes ?? null,
  });
  logger().info("admin.song status changed", { songId, status, actorId });
  return { song, action };
}

/**
 * Restore an incorrectly removed/unpublished song back to `published` (SPEC §15
 * "restore incorrectly removed content"). Sets `published_at` to now. Rejects
 * restoring a song that is mid-processing/failed — only moderator-removed
 * content is restorable here.
 */
export async function restoreSong(
  store: AdminStore,
  actorId: string,
  songId: string,
  notes?: string,
): Promise<{ song: SongRow; action: ActionRow | null }> {
  const current = requireSong(await store.getSong(songId), songId);
  if (current.status !== "removed" && current.status !== "unpublished") {
    throw AppError.conflict(
      `Song is '${current.status}', not a moderator-removed state; nothing to restore`,
    );
  }
  const song = await store.setSongStatus(songId, "published", new Date().toISOString());
  const action = await audit(store, {
    actor_id: actorId,
    action: "restore",
    target_type: "song",
    target_id: songId,
    notes: notes ?? null,
  });
  logger().info("admin.song restored", { songId, actorId, from: current.status });
  return { song, action };
}

// --- Artists (accounts): suspend / restore ----------------------------------

/** Suspend an artist account (SPEC §15). Idempotent. */
export async function suspendArtist(
  store: AdminStore,
  actorId: string,
  artistId: string,
  notes?: string,
): Promise<{ artist: ArtistRow; action: ActionRow | null }> {
  requireArtist(await store.getArtist(artistId), artistId);
  const artist = await store.setArtistSuspended(artistId, true);
  const action = await audit(store, {
    actor_id: actorId,
    action: "suspend_artist",
    target_type: "artist",
    target_id: artistId,
    notes: notes ?? null,
  });
  logger().info("admin.artist suspended", { artistId, actorId });
  return { artist, action };
}

/** Restore (un-suspend) an artist account (SPEC §15). Idempotent. */
export async function restoreArtist(
  store: AdminStore,
  actorId: string,
  artistId: string,
  notes?: string,
): Promise<{ artist: ArtistRow; action: ActionRow | null }> {
  requireArtist(await store.getArtist(artistId), artistId);
  const artist = await store.setArtistSuspended(artistId, false);
  const action = await audit(store, {
    actor_id: actorId,
    action: "restore",
    target_type: "artist",
    target_id: artistId,
    notes: notes ?? null,
  });
  logger().info("admin.artist restored", { artistId, actorId });
  return { artist, action };
}

/**
 * Block a user account (admin-level, SPEC §15). No `profiles` block column
 * exists yet (see rootLevelNeeds), so this records the authoritative audit
 * action; enforcement state wiring lands with that migration.
 */
export async function adminBlockUser(
  store: AdminStore,
  actorId: string,
  userId: string,
  notes?: string,
): Promise<{ action: ActionRow | null }> {
  const exists = await store.profileExists(userId);
  if (!exists) throw AppError.notFound(`User not found: ${userId}`);
  const action = await audit(store, {
    actor_id: actorId,
    action: "block_user",
    target_type: "user",
    target_id: userId,
    notes: notes ?? null,
  });
  logger().info("admin.user blocked (audit)", { userId, actorId });
  return { action };
}

// --- Featured placement -----------------------------------------------------

/** Approve (or revoke) admin-curated featured placement for a campaign (SPEC §11). */
export async function setCampaignFeatured(
  store: AdminStore,
  actorId: string,
  campaignId: string,
  featured: boolean,
  notes?: string,
): Promise<{ campaign: CampaignRow; action: ActionRow | null }> {
  const current = await store.getCampaign(campaignId);
  if (!current) throw AppError.notFound(`Campaign not found: ${campaignId}`);
  const campaign = await store.setCampaignFeatured(campaignId, featured);
  const action = featured
    ? await audit(store, {
        actor_id: actorId,
        action: "approve_featured",
        target_type: "campaign",
        target_id: campaignId,
        notes: notes ?? null,
      })
    : null;
  logger().info("admin.campaign featured set", { campaignId, featured, actorId });
  return { campaign, action };
}

/**
 * Decide an artist's featured-placement request (SPEC §11, §15; PHASE6 §3). This
 * is the ONLY path that flips `campaigns.featured` true — it lives in the admin
 * module behind `requireAdmin` (service-role), so an artist can never self-grant
 * featuring; they may only REQUEST it. On approve: mark the request approved and
 * set `campaigns.featured = true` (audited `approve_featured`). On deny: mark the
 * request rejected and leave `featured` untouched. A request may be decided once.
 */
export async function decideFeaturedPlacement(
  store: AdminStore,
  actorId: string,
  input: FeaturedPlacementDecisionInput,
): Promise<{ request: FeaturedRequestRow; campaign: CampaignRow | null; action: ActionRow | null }> {
  const req = await store.getFeaturedRequest(input.request_id);
  if (!req) throw AppError.notFound(`Featured-placement request not found: ${input.request_id}`);
  if (req.status !== "pending") {
    throw AppError.conflict(`Request already ${req.status}; a decision is final`);
  }
  const status = input.approve ? "approved" : "rejected";
  const request = await store.decideFeaturedRequest({
    request_id: input.request_id,
    status,
    decision_note: input.decision_note,
    decided_by: actorId,
  });

  let campaign: CampaignRow | null = null;
  let action: ActionRow | null = null;
  if (input.approve) {
    campaign = await store.setCampaignFeatured(req.campaign_id, true);
    action = await audit(store, {
      actor_id: actorId,
      action: "approve_featured",
      target_type: "campaign",
      target_id: req.campaign_id,
      notes: input.decision_note ?? null,
    });
  }
  logger().info("admin.featured decision", { requestId: input.request_id, approve: input.approve, actorId });
  return { request, campaign, action };
}

// --- Report review ----------------------------------------------------------

/** List reports (optionally filtered by status), newest first. */
export function listReports(store: AdminStore, q: ListQuery): Promise<Page<ReportRow>> {
  return store.listReports(q);
}

/** Fetch a single report. */
export async function getReport(store: AdminStore, reportId: string): Promise<ReportRow> {
  const r = await store.getReport(reportId);
  if (!r) throw AppError.notFound(`Report not found: ${reportId}`);
  return r;
}

/**
 * Resolve a report by setting its status (SPEC §15). Records a `dismiss_report`
 * audit action when the decision is `dismissed` (the only report-review value in
 * the `moderation_actions` enum). When a report is `actioned`, the concrete
 * enforcement — `setSongRemoval` / `suspendArtist` / etc. — is the separately
 * audited step, keeping one audit row per real action rather than a duplicate.
 */
export async function reviewReport(
  store: AdminStore,
  actorId: string,
  reportId: string,
  status: ReportRow["status"],
  notes?: string,
): Promise<{ report: ReportRow; action: ActionRow | null }> {
  const current = await store.getReport(reportId);
  if (!current) throw AppError.notFound(`Report not found: ${reportId}`);
  const report = await store.setReportStatus(reportId, status);
  const action =
    status === "dismissed"
      ? await audit(store, {
          actor_id: actorId,
          action: "dismiss_report",
          target_type: current.target_type,
          target_id: current.target_id,
          report_id: reportId,
          notes: notes ?? null,
        })
      : null;
  logger().info("admin.report reviewed", { reportId, status, actorId });
  return { report, action };
}

// --- Takedown review --------------------------------------------------------

/** List copyright takedown requests (optionally by status), newest first. */
export function listTakedowns(store: AdminStore, q: ListQuery): Promise<Page<TakedownRow>> {
  return store.listTakedowns(q);
}

/** Fetch a single takedown request. */
export async function getTakedown(store: AdminStore, requestId: string): Promise<TakedownRow> {
  const r = await store.getTakedown(requestId);
  if (!r) throw AppError.notFound(`Takedown request not found: ${requestId}`);
  return r;
}

/**
 * Decide a copyright / DMCA takedown request (SPEC §15 "manage takedowns",
 * §18 reverse path). Actioning a takedown is the legal decision to remove the
 * infringing work, so it ATOMICALLY unpublishes the offending song via the
 * `moderation_takedown` RPC (migration 0010) — the song flips to `unpublished`
 * + published_at cleared AND an immutable `moderation_actions` audit row is
 * appended in one transaction — and then marks the request `actioned`. A
 * `dismissed`/other decision only updates the request status; no content moves.
 *
 * NOTE: the RPC's `p_report_id` links a `public.reports` row; a copyright
 * request is a `copyright_requests` row (a different table), so the request id
 * travels in the audit `notes` rather than the FK column. The song-unpublish +
 * audit remain atomic; the request-status flip is secondary bookkeeping.
 */
export async function decideTakedown(
  store: AdminStore,
  actorId: string,
  requestId: string,
  status: TakedownRow["status"],
): Promise<{ takedown: TakedownRow; enforcement: TakedownResult | null }> {
  const current = await store.getTakedown(requestId);
  if (!current) throw AppError.notFound(`Takedown request not found: ${requestId}`);

  let enforcement: TakedownResult | null = null;
  if (status === "actioned") {
    enforcement = await store.moderationTakedown({
      actor_id: actorId,
      target_type: "song",
      target_id: current.song_id,
      rpc_action: "unpublish_song",
      report_id: null,
      notes: `copyright takedown ${requestId}`,
    });
  }
  const takedown = await store.setTakedownStatus(requestId, status);
  logger().info("admin.takedown decided", { requestId, status, actorId, unpublished: enforcement !== null });
  return { takedown, enforcement };
}

// --- Atomic takedown + report-driven enforcement (SPEC §15, §18) ------------

/** Enforcement verbs the atomic `moderation_takedown` RPC covers (song/campaign). */
const SONG_TAKEDOWN_ACTIONS: ReadonlySet<TakedownAction> = new Set([
  "unpublish_song",
  "remove_song",
]);
const CAMPAIGN_TAKEDOWN_ACTIONS: ReadonlySet<TakedownAction> = new Set(["unpublish_campaign"]);

/**
 * Apply an atomic content takedown (song/campaign) through the
 * `moderation_takedown` RPC. The authoritative state change, the immutable
 * audit row, and (when `reportId` is given) the source report's status flip all
 * commit together. Validates that the verb matches the target type so a
 * song verb can never be applied to a campaign and vice-versa.
 */
export async function takedownContent(
  store: AdminStore,
  actorId: string,
  input: {
    targetType: "song" | "campaign";
    targetId: string;
    rpcAction: TakedownRpcAction;
    reportId?: string | null;
    notes?: string | null;
  },
): Promise<TakedownResult> {
  const songVerbs = new Set<TakedownRpcAction>(["unpublish_song", "remove_song", "restore"]);
  const campaignVerbs = new Set<TakedownRpcAction>(["unpublish_campaign", "restore"]);
  const ok =
    input.targetType === "song" ? songVerbs.has(input.rpcAction) : campaignVerbs.has(input.rpcAction);
  if (!ok) {
    throw AppError.badRequest(`Action '${input.rpcAction}' is not valid for a ${input.targetType}`);
  }
  const res = await store.moderationTakedown({
    actor_id: actorId,
    target_type: input.targetType,
    target_id: input.targetId,
    rpc_action: input.rpcAction,
    report_id: input.reportId ?? null,
    notes: input.notes ?? null,
  });
  logger().info("admin.takedown applied", {
    targetType: input.targetType,
    targetId: input.targetId,
    action: input.rpcAction,
    actorId,
    reportId: input.reportId ?? null,
  });
  return res;
}

/** Unpublish a campaign (moderation takedown — SPEC §15). Atomic via RPC. */
export function unpublishCampaign(
  store: AdminStore,
  actorId: string,
  campaignId: string,
  notes?: string,
): Promise<TakedownResult> {
  return takedownContent(store, actorId, {
    targetType: "campaign",
    targetId: campaignId,
    rpcAction: "unpublish_campaign",
    notes: notes ?? null,
  });
}

/** Restore a moderation-hidden campaign (SPEC §15 "restore incorrectly removed"). */
export function restoreCampaign(
  store: AdminStore,
  actorId: string,
  campaignId: string,
  notes?: string,
): Promise<TakedownResult> {
  return takedownContent(store, actorId, {
    targetType: "campaign",
    targetId: campaignId,
    rpcAction: "restore",
    notes: notes ?? null,
  });
}

/**
 * The result of deciding a queued report. One of `enforcement` (atomic
 * song/campaign takedown via RPC) or `action` (the audit row for an
 * artist-suspension / user-block / dismissal) is populated; `report` always
 * reflects the report's new status.
 */
export interface ReportDecisionResult {
  report: ReportRow;
  enforcement: TakedownResult | null;
  action: ActionRow | null;
}

/**
 * Decide a queued report (SPEC §15 report → moderation queue → enforcement; the
 * §18 takedown reverse path). This is the admin/service-role-only entry point
 * that turns a player/artist report into an authoritative decision — a reporter
 * can NEVER reach it (authority boundary).
 *
 *   - `dismissed` — close the report with a `dismiss_report` audit row; no
 *     content moves.
 *   - `actioned`  — apply the enforcement `action`. Song/campaign takedowns go
 *     through the atomic `moderation_takedown` RPC (which also flips the report
 *     to `actioned`); artist-suspension / user-block flip the report + append
 *     an audit row here. The enforcement verb MUST match the report's target
 *     type, else `bad_request` (a song verb cannot action a user report).
 *
 * A report that is already terminal (`actioned`/`dismissed`) cannot be decided
 * again (`conflict`) — decisions are final, mirroring featured-placement.
 */
export async function decideReport(
  store: AdminStore,
  actorId: string,
  reportId: string,
  decision: ReportDecision,
): Promise<ReportDecisionResult> {
  const report = await store.getReport(reportId);
  if (!report) throw AppError.notFound(`Report not found: ${reportId}`);
  if (report.status === "actioned" || report.status === "dismissed") {
    throw AppError.conflict(`Report already ${report.status}; a decision is final`);
  }

  // Dismissal (explicit status, or the non-destructive `dismiss` verb).
  if (decision.status === "dismissed" || decision.action === "dismiss") {
    const updated = await store.setReportStatus(reportId, "dismissed");
    const action = await audit(store, {
      actor_id: actorId,
      action: "dismiss_report",
      target_type: report.target_type,
      target_id: report.target_id,
      report_id: reportId,
      notes: decision.notes ?? null,
    });
    logger().info("admin.report dismissed", { reportId, actorId });
    return { report: updated, enforcement: null, action };
  }

  // Actioning requires an enforcement verb (the `dismiss` verb is handled above).
  const act = decision.action;
  if (!act) {
    throw AppError.badRequest("An enforcement action is required to action a report");
  }

  const mismatch = (): never => {
    throw AppError.badRequest(`Action '${act}' does not match report target '${report.target_type}'`);
  };

  // Song/campaign takedowns: atomic RPC (also flips this report to `actioned`).
  if (SONG_TAKEDOWN_ACTIONS.has(act)) {
    if (report.target_type !== "song") mismatch();
    const enforcement = await takedownContent(store, actorId, {
      targetType: "song",
      targetId: report.target_id,
      rpcAction: act as TakedownRpcAction,
      reportId,
      notes: decision.notes ?? null,
    });
    const updated = (await store.getReport(reportId)) ?? report;
    return { report: updated, enforcement, action: null };
  }
  if (CAMPAIGN_TAKEDOWN_ACTIONS.has(act)) {
    if (report.target_type !== "campaign") mismatch();
    const enforcement = await takedownContent(store, actorId, {
      targetType: "campaign",
      targetId: report.target_id,
      rpcAction: "unpublish_campaign",
      reportId,
      notes: decision.notes ?? null,
    });
    const updated = (await store.getReport(reportId)) ?? report;
    return { report: updated, enforcement, action: null };
  }
  if (act === "restore") {
    const targetType =
      report.target_type === "song" ? "song" : report.target_type === "campaign" ? "campaign" : mismatch();
    const enforcement = await takedownContent(store, actorId, {
      targetType,
      targetId: report.target_id,
      rpcAction: "restore",
      reportId,
      notes: decision.notes ?? null,
    });
    const updated = (await store.getReport(reportId)) ?? report;
    return { report: updated, enforcement, action: null };
  }

  // Non-RPC enforcement (no song/campaign state): suspend artist / block user.
  if (act === "suspend_artist") {
    if (report.target_type !== "artist") mismatch();
    requireArtist(await store.getArtist(report.target_id), report.target_id);
    await store.setArtistSuspended(report.target_id, true);
    const updated = await store.setReportStatus(reportId, "actioned");
    const action = await audit(store, {
      actor_id: actorId,
      action: "suspend_artist",
      target_type: "artist",
      target_id: report.target_id,
      report_id: reportId,
      notes: decision.notes ?? null,
    });
    logger().info("admin.report actioned (suspend_artist)", { reportId, actorId });
    return { report: updated, enforcement: null, action };
  }
  if (act === "block_user") {
    if (report.target_type !== "user") mismatch();
    if (!(await store.profileExists(report.target_id))) {
      throw AppError.notFound(`User not found: ${report.target_id}`);
    }
    const updated = await store.setReportStatus(reportId, "actioned");
    const action = await audit(store, {
      actor_id: actorId,
      action: "block_user",
      target_type: "user",
      target_id: report.target_id,
      report_id: reportId,
      notes: decision.notes ?? null,
    });
    logger().info("admin.report actioned (block_user)", { reportId, actorId });
    return { report: updated, enforcement: null, action };
  }

  // Unreachable given the TakedownAction enum, but fail closed.
  throw AppError.badRequest(`Unsupported enforcement action: ${act}`);
}

// --- Campaign review + moderation history -----------------------------------

/** List campaigns for review (optionally by status). */
export function listCampaigns(store: AdminStore, q: ListQuery): Promise<Page<CampaignRow>> {
  return store.listCampaigns(q);
}

/** Review moderation history (audit trail), newest first. */
export function listModerationHistory(
  store: AdminStore,
  q: ListQuery & { targetId?: string },
): Promise<Page<ActionRow>> {
  return store.listActions(q);
}
