/**
 * Moderation service tests (SPEC §23 — report creation; abuse dedupe; block
 * rules). Pure unit tests over an in-memory `ModerationStore` fake — no network,
 * no Supabase. Run with:
 *   cd services/api && node --import tsx --test "src/modules/moderation/*.test.ts"
 */
import { test } from "vitest";
import assert from "node:assert/strict";
import type { AppError } from "@songmoney/shared";
import type { CreateReportRequest, CreateTakedownRequest } from "@songmoney/contracts";
import type {
  ModerationStore,
  ReportRow,
  TakedownRow,
  BlockRow,
  InsertReportInput,
  InsertTakedownInput,
} from "./store.js";
import * as svc from "./service.js";

let seq = 0;
const uuid = () => `00000000-0000-4000-8000-${String(++seq).padStart(12, "0")}`;

class FakeStore implements ModerationStore {
  songs = new Set<string>();
  artists = new Set<string>();
  campaigns = new Set<string>();
  profiles = new Set<string>();
  reports: ReportRow[] = [];
  takedowns: TakedownRow[] = [];
  blocks: BlockRow[] = [];

  async targetExists(type: "song" | "artist" | "campaign", id: string): Promise<boolean> {
    const set = type === "song" ? this.songs : type === "artist" ? this.artists : this.campaigns;
    return set.has(id);
  }
  async profileExists(userId: string): Promise<boolean> {
    return this.profiles.has(userId);
  }
  async songExists(songId: string): Promise<boolean> {
    return this.songs.has(songId);
  }
  async findOpenReport(
    reporterId: string,
    type: ReportRow["target_type"],
    id: string,
    reason: ReportRow["reason"],
  ): Promise<ReportRow | null> {
    return (
      this.reports.find(
        (r) =>
          r.reporter_id === reporterId &&
          r.target_type === type &&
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
      created_at: new Date().toISOString(),
    };
    this.reports.push(row);
    return row;
  }
  async insertTakedown(input: InsertTakedownInput): Promise<TakedownRow> {
    const row: TakedownRow = {
      id: uuid(),
      song_id: input.song_id,
      status: "open",
      created_at: new Date().toISOString(),
    };
    this.takedowns.push(row);
    return row;
  }
  async upsertBlock(blockerId: string, blockedId: string): Promise<BlockRow> {
    const existing = this.blocks.find((b) => b.blocker_id === blockerId && b.blocked_id === blockedId);
    if (existing) return existing;
    const row: BlockRow = { id: uuid(), blocker_id: blockerId, blocked_id: blockedId, created_at: new Date().toISOString() };
    this.blocks.push(row);
    return row;
  }
  async deleteBlock(blockerId: string, blockedId: string): Promise<boolean> {
    const before = this.blocks.length;
    this.blocks = this.blocks.filter((b) => !(b.blocker_id === blockerId && b.blocked_id === blockedId));
    return this.blocks.length < before;
  }
  async listBlocks(blockerId: string): Promise<BlockRow[]> {
    return this.blocks.filter((b) => b.blocker_id === blockerId);
  }
  async listBlockedByUser(blockerId: string): Promise<string[]> {
    return this.blocks.filter((b) => b.blocker_id === blockerId).map((b) => b.blocked_id);
  }
  async listBlockRelations(userId: string): Promise<string[]> {
    const others = new Set<string>();
    for (const b of this.blocks) {
      if (b.blocker_id === userId) others.add(b.blocked_id);
      else if (b.blocked_id === userId) others.add(b.blocker_id);
    }
    return [...others];
  }
}

async function expectError(fn: () => Promise<unknown>, code: string): Promise<void> {
  try {
    await fn();
    assert.fail(`expected AppError '${code}' but none thrown`);
  } catch (e) {
    assert.equal((e as AppError).code, code, `expected code ${code}, got ${(e as AppError).code}`);
  }
}

test("createReport persists a report for an existing target", async () => {
  const store = new FakeStore();
  const song = uuid();
  store.songs.add(song);
  const reporter = uuid();
  const req: CreateReportRequest = { target_type: "song", target_id: song, reason: "spam" };

  const res = await svc.createReport(store, reporter, req);
  assert.equal(res.status, "open");
  assert.equal(store.reports.length, 1);
  assert.equal(store.reports[0]!.reporter_id, reporter);
  assert.equal(store.reports[0]!.target_id, song);
});

test("createReport rejects a report against a non-existent target (404)", async () => {
  const store = new FakeStore();
  const req: CreateReportRequest = { target_type: "song", target_id: uuid(), reason: "copyright" };
  await expectError(() => svc.createReport(store, uuid(), req), "not_found");
  assert.equal(store.reports.length, 0);
});

test("createReport dedupes a repeat open report (same reporter, target, reason)", async () => {
  const store = new FakeStore();
  const song = uuid();
  store.songs.add(song);
  const reporter = uuid();
  const req: CreateReportRequest = { target_type: "song", target_id: song, reason: "spam" };

  const first = await svc.createReport(store, reporter, req);
  const second = await svc.createReport(store, reporter, req);
  assert.equal(second.report_id, first.report_id);
  assert.equal(store.reports.length, 1, "no duplicate open report row");

  // A different reason is a distinct report.
  await svc.createReport(store, reporter, { ...req, reason: "inappropriate_content" });
  assert.equal(store.reports.length, 2);
});

test("createTakedown records a copyright request for an existing song", async () => {
  const store = new FakeStore();
  const song = uuid();
  store.songs.add(song);
  const req: CreateTakedownRequest = {
    song_id: song,
    claimant_name: "Jane Rights",
    claimant_email: "jane@example.com",
    complaint_details: "This infringes my master recording.",
    sworn_statement: true,
  };
  const res = await svc.createTakedown(store, req);
  assert.equal(res.status, "open");
  assert.equal(store.takedowns.length, 1);
});

test("createTakedown rejects an unknown song (404)", async () => {
  const store = new FakeStore();
  const req: CreateTakedownRequest = {
    song_id: uuid(),
    claimant_name: "Jane",
    claimant_email: "jane@example.com",
    complaint_details: "x",
    sworn_statement: true,
  };
  await expectError(() => svc.createTakedown(store, req), "not_found");
});

test("blockUser is idempotent and forbids self-block / unknown user", async () => {
  const store = new FakeStore();
  const me = uuid();
  const other = uuid();
  store.profiles.add(me);
  store.profiles.add(other);

  await expectError(() => svc.blockUser(store, me, me), "bad_request");
  await expectError(() => svc.blockUser(store, me, uuid()), "not_found");

  const a = await svc.blockUser(store, me, other);
  const b = await svc.blockUser(store, me, other);
  assert.equal(a.blocked_user_id, other);
  assert.equal(store.blocks.length, 1, "re-block does not duplicate");
  assert.equal(b.blocked_user_id, other);

  const list = await svc.listBlocks(store, me);
  assert.equal(list.blocks.length, 1);
});

test("unblockUser reports whether a block was removed", async () => {
  const store = new FakeStore();
  const me = uuid();
  const other = uuid();
  store.profiles.add(me);
  store.profiles.add(other);
  await svc.blockUser(store, me, other);

  assert.deepEqual(await svc.unblockUser(store, me, other), { removed: true });
  assert.deepEqual(await svc.unblockUser(store, me, other), { removed: false });
  assert.equal(store.blocks.length, 0);
});
