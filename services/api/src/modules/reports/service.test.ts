/**
 * Reports service tests (Phase-7, SPEC §23 — report → moderation queue). Pure
 * unit tests over an in-memory `ReportsStore` fake — no network, no Supabase.
 * Covers every `ReportKind` (incl. the Phase-7 `user` target), the open-report
 * dedupe, the non-existent-target rejection, self-report rejection, and the
 * caller's own-reports listing. Run with:
 *   cd services/api && npx vitest run src/modules/reports
 */
import { test } from "vitest";
import assert from "node:assert/strict";
import type { AppError } from "@songmoney/shared";
import type { CreateReportInput, ReportKind, ReportReason } from "@songmoney/contracts";
import type { ReportsStore, ReportRow, InsertReportInput } from "./store.js";
import * as svc from "./service.js";

let seq = 0;
const uuid = () => `00000000-0000-4000-8000-${String(++seq).padStart(12, "0")}`;

class FakeStore implements ReportsStore {
  songs = new Set<string>();
  artists = new Set<string>();
  campaigns = new Set<string>();
  profiles = new Set<string>();
  reports: ReportRow[] = [];

  private set(kind: ReportKind): Set<string> {
    return kind === "song"
      ? this.songs
      : kind === "artist"
        ? this.artists
        : kind === "campaign"
          ? this.campaigns
          : this.profiles;
  }

  async targetExists(kind: ReportKind, id: string): Promise<boolean> {
    return this.set(kind).has(id);
  }
  async findOpenReport(
    reporterId: string,
    kind: ReportKind,
    id: string,
    reason: ReportReason,
  ): Promise<ReportRow | null> {
    return (
      this.reports.find(
        (r) =>
          r.reporter_id === reporterId &&
          r.target_type === kind &&
          r.target_id === id &&
          r.reason === reason &&
          (r.status === "open" || r.status === "under_review"),
      ) ?? null
    );
  }
  async insertReport(input: InsertReportInput): Promise<ReportRow> {
    const row: ReportRow = {
      id: uuid(),
      reporter_id: input.reporter_id,
      target_type: input.target_type,
      target_id: input.target_id,
      reason: input.reason,
      details: input.details,
      status: "open",
      created_at: new Date(Date.now() + this.reports.length).toISOString(),
    };
    this.reports.push(row);
    return row;
  }
  async listByReporter(reporterId: string): Promise<ReportRow[]> {
    return this.reports
      .filter((r) => r.reporter_id === reporterId)
      .sort((a, b) => b.created_at.localeCompare(a.created_at));
  }
}

async function expectError(fn: () => Promise<unknown>, code: string): Promise<void> {
  try {
    await fn();
    assert.fail(`expected AppError '${code}' but none thrown`);
  } catch (e) {
    assert.equal((e as AppError).code, code, `expected ${code}, got ${(e as AppError).code}`);
  }
}

test("createReport enters a report into the queue for each ReportKind", async () => {
  const store = new FakeStore();
  const reporter = uuid();
  const song = uuid();
  const artist = uuid();
  const campaign = uuid();
  const user = uuid();
  store.songs.add(song);
  store.artists.add(artist);
  store.campaigns.add(campaign);
  store.profiles.add(user);

  const cases: Array<{ kind: ReportKind; id: string }> = [
    { kind: "song", id: song },
    { kind: "artist", id: artist },
    { kind: "campaign", id: campaign },
    { kind: "user", id: user },
  ];
  for (const { kind, id } of cases) {
    const res = await svc.createReport(store, reporter, { kind, target_id: id, reason: "spam" });
    assert.equal(res.status, "open");
  }
  assert.equal(store.reports.length, 4, "one open report per kind");
  assert.ok(store.reports.every((r) => r.reporter_id === reporter), "reporter asserted server-side");
});

test("createReport persists the Phase-7 `user` target with harassment reason", async () => {
  const store = new FakeStore();
  const reporter = uuid();
  const target = uuid();
  store.profiles.add(target);
  const input: CreateReportInput = {
    kind: "user",
    target_id: target,
    reason: "impersonation",
    details: "pretending to be a verified artist",
  };
  const res = await svc.createReport(store, reporter, input);
  assert.equal(res.status, "open");
  assert.equal(store.reports[0]!.target_type, "user");
  assert.equal(store.reports[0]!.details, "pretending to be a verified artist");
});

test("createReport rejects a report against a non-existent target (404)", async () => {
  const store = new FakeStore();
  await expectError(
    () => svc.createReport(store, uuid(), { kind: "song", target_id: uuid(), reason: "copyright" }),
    "not_found",
  );
  assert.equal(store.reports.length, 0);
});

test("createReport rejects a self-report (bad_request)", async () => {
  const store = new FakeStore();
  const me = uuid();
  store.profiles.add(me);
  await expectError(
    () => svc.createReport(store, me, { kind: "user", target_id: me, reason: "other" }),
    "bad_request",
  );
  assert.equal(store.reports.length, 0);
});

test("createReport dedupes a repeat open report (same reporter, target, reason)", async () => {
  const store = new FakeStore();
  const reporter = uuid();
  const song = uuid();
  store.songs.add(song);
  const input: CreateReportInput = { kind: "song", target_id: song, reason: "copyright" };

  const first = await svc.createReport(store, reporter, input);
  const second = await svc.createReport(store, reporter, input);
  assert.equal(second.report_id, first.report_id);
  assert.equal(store.reports.length, 1, "no duplicate open row");

  // A different reason is a distinct report.
  await svc.createReport(store, reporter, { ...input, reason: "spam" });
  assert.equal(store.reports.length, 2);
});

test("listMyReports returns only the caller's own reports, newest first", async () => {
  const store = new FakeStore();
  const me = uuid();
  const other = uuid();
  const song = uuid();
  const song2 = uuid();
  store.songs.add(song);
  store.songs.add(song2);
  await svc.createReport(store, me, { kind: "song", target_id: song, reason: "spam" });
  await svc.createReport(store, me, { kind: "song", target_id: song2, reason: "spam" });
  await svc.createReport(store, other, { kind: "song", target_id: song, reason: "spam" });

  const mine = await svc.listMyReports(store, me);
  assert.equal(mine.items.length, 2);
  assert.ok(mine.items.every((r) => r.reporter_id === me));
  assert.ok(mine.items[0]!.created_at >= mine.items[1]!.created_at, "newest first");
});
