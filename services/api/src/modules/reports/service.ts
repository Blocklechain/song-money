/**
 * Reports service logic (Phase-7, SPEC §15). Pure functions over `ReportsStore`
 * — no HTTP, no Supabase — so every rule here is unit-tested with an in-memory
 * fake (see `service.test.ts`). Handlers in `routes.ts` are thin adapters.
 *
 * This is the broader player-facing content-reporting surface. It mirrors the
 * Phase-1 `modules/moderation` report logic but over the wider `ReportKind`
 * (adds `user`, so a player can report another account for harassment /
 * impersonation). The report ENTERS the shared moderation queue (`public.reports`);
 * ADMIN review + enforcement lives behind the admin surface — a player can only
 * file a report, never decide one (authority boundary, SPEC §14/§15).
 */
import { AppError } from "@songmoney/shared";
import type { CreateReportInput, CreateReportResponse } from "@songmoney/contracts";
import type { ReportsStore, ReportRow } from "./store.js";
import { logger } from "../../logger.js";

/**
 * POST /reports — file a content report over the broader `ReportKind`. The
 * reporter is the authenticated principal, never trusted from the body. Reports
 * against a non-existent target are rejected (404). Dedupe: a reporter
 * re-reporting the same target for the same reason while a prior report is still
 * open returns that existing report rather than stacking duplicate open rows
 * (basic abuse resistance — identical to the Phase-1 moderation behaviour).
 *
 * A player cannot report themselves (`user` kind) — that is a no-op the queue
 * should never carry.
 */
export async function createReport(
  store: ReportsStore,
  reporterId: string,
  input: CreateReportInput,
): Promise<CreateReportResponse> {
  if (input.kind === "user" && input.target_id === reporterId) {
    throw AppError.badRequest("You cannot report yourself");
  }

  const exists = await store.targetExists(input.kind, input.target_id);
  if (!exists) {
    throw AppError.notFound(`Report target not found: ${input.kind} ${input.target_id}`);
  }

  const existing = await store.findOpenReport(reporterId, input.kind, input.target_id, input.reason);
  if (existing) {
    logger().info("reports.report deduped", { reportId: existing.id, kind: input.kind });
    return { report_id: existing.id, status: existing.status, created_at: existing.created_at };
  }

  const row = await store.insertReport({
    reporter_id: reporterId,
    target_type: input.kind,
    target_id: input.target_id,
    reason: input.reason,
    details: input.details ?? null,
  });
  logger().info("reports.report created", { reportId: row.id, kind: input.kind, reason: input.reason });
  return { report_id: row.id, status: row.status, created_at: row.created_at };
}

/** GET /reports/mine — the caller's own reports, newest first. */
export async function listMyReports(
  store: ReportsStore,
  reporterId: string,
): Promise<{ items: ReportRow[] }> {
  const items = await store.listByReporter(reporterId);
  return { items };
}
