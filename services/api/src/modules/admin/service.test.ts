/**
 * Admin service tests (SPEC §23 — unpublish + restore; enforcement + audit).
 * Pure unit tests over an in-memory `AdminStore` fake. Run with:
 *   cd services/api && node --import tsx --test "src/modules/admin/*.test.ts"
 */
import { test } from "vitest";
import assert from "node:assert/strict";
import { AppError } from "@songmoney/shared";
import type {
  AdminStore,
  SongRow,
  ArtistRow,
  CampaignRow,
  FeaturedRequestRow,
  ReportRow,
  TakedownRow,
  ActionRow,
  ModerationActionKind,
  Page,
  ListQuery,
  RecordActionInput,
  TakedownInput,
  TakedownResult,
} from "./store.js";
import * as svc from "./service.js";

let seq = 0;
const uuid = () => `00000000-0000-4000-8000-${String(++seq).padStart(12, "0")}`;

class FakeStore implements AdminStore {
  songs = new Map<string, SongRow>();
  artists = new Map<string, ArtistRow>();
  campaigns = new Map<string, CampaignRow>();
  reports = new Map<string, ReportRow>();
  featuredRequests = new Map<string, FeaturedRequestRow>();
  takedowns = new Map<string, TakedownRow>();
  profiles = new Set<string>();
  actions: ActionRow[] = [];
  /** When true, recordAction throws — to prove the audit-failure path. */
  breakAudit = false;

  async getSong(id: string) {
    return this.songs.get(id) ?? null;
  }
  async setSongStatus(id: string, status: string, publishedAt: string | null) {
    const row = this.songs.get(id)!;
    const next = { ...row, status, published_at: publishedAt };
    this.songs.set(id, next);
    return next;
  }
  async getArtist(id: string) {
    return this.artists.get(id) ?? null;
  }
  async setArtistSuspended(id: string, suspended: boolean) {
    const row = this.artists.get(id)!;
    const next = { ...row, suspended };
    this.artists.set(id, next);
    return next;
  }
  async listCampaigns(q: ListQuery): Promise<Page<CampaignRow>> {
    const items = [...this.campaigns.values()].filter((c) => !q.status || c.status === q.status);
    return { items: items.slice(0, q.limit), nextCursor: null };
  }
  async getCampaign(id: string) {
    return this.campaigns.get(id) ?? null;
  }
  async setCampaignFeatured(id: string, featured: boolean) {
    const row = this.campaigns.get(id)!;
    const next = { ...row, featured };
    this.campaigns.set(id, next);
    return next;
  }
  async listReports(q: ListQuery): Promise<Page<ReportRow>> {
    const items = [...this.reports.values()].filter((r) => !q.status || r.status === q.status);
    return { items: items.slice(0, q.limit), nextCursor: null };
  }
  async getReport(id: string) {
    return this.reports.get(id) ?? null;
  }
  async setReportStatus(id: string, status: string) {
    const row = this.reports.get(id)!;
    const next = { ...row, status };
    this.reports.set(id, next);
    return next;
  }
  async listTakedowns(q: ListQuery): Promise<Page<TakedownRow>> {
    const items = [...this.takedowns.values()].filter((t) => !q.status || t.status === q.status);
    return { items: items.slice(0, q.limit), nextCursor: null };
  }
  async getTakedown(id: string) {
    return this.takedowns.get(id) ?? null;
  }
  async setTakedownStatus(id: string, status: string) {
    const row = this.takedowns.get(id)!;
    const next = { ...row, status };
    this.takedowns.set(id, next);
    return next;
  }
  async getFeaturedRequest(id: string) {
    return this.featuredRequests.get(id) ?? null;
  }
  async decideFeaturedRequest(input: {
    request_id: string;
    status: "approved" | "rejected";
    decision_note: string | null;
    decided_by: string;
  }) {
    const row = this.featuredRequests.get(input.request_id)!;
    const next: FeaturedRequestRow = {
      ...row,
      status: input.status,
      decision_note: input.decision_note,
      decided_at: new Date().toISOString(),
      decided_by: input.decided_by,
    };
    this.featuredRequests.set(input.request_id, next);
    return next;
  }
  async profileExists(userId: string) {
    return this.profiles.has(userId);
  }
  async recordAction(input: RecordActionInput): Promise<ActionRow> {
    if (this.breakAudit) throw new Error("audit table unavailable");
    const row: ActionRow = {
      id: uuid(),
      actor_id: input.actor_id,
      action: input.action,
      target_type: input.target_type,
      target_id: input.target_id,
      report_id: input.report_id ?? null,
      notes: input.notes ?? null,
      created_at: new Date().toISOString(),
    };
    this.actions.push(row);
    return row;
  }
  async listActions(q: ListQuery & { targetId?: string }): Promise<Page<ActionRow>> {
    const items = this.actions.filter((a) => !q.targetId || a.target_id === q.targetId);
    return { items: items.slice(0, q.limit), nextCursor: null };
  }

  /**
   * In-memory mirror of the `moderation_takedown` RPC: ONE logical transaction
   * that mutates the song/campaign, appends an immutable audit row, and flips a
   * linked report to `actioned`. Mimics the RPC raising `not found` on an
   * unknown target so the service's error mapping is exercised.
   */
  async moderationTakedown(input: TakedownInput): Promise<TakedownResult> {
    let verb: ModerationActionKind;
    if (input.target_type === "song") {
      const song = this.songs.get(input.target_id);
      if (!song) throw AppError.notFound(`song not found: ${input.target_id}`);
      if (input.rpc_action === "unpublish_song") {
        this.songs.set(input.target_id, { ...song, status: "unpublished", published_at: null });
        verb = "unpublish";
      } else if (input.rpc_action === "remove_song") {
        this.songs.set(input.target_id, { ...song, status: "removed", published_at: null });
        verb = "remove_song";
      } else {
        this.songs.set(input.target_id, { ...song, status: "published", published_at: new Date().toISOString() });
        verb = "restore";
      }
    } else {
      const campaign = this.campaigns.get(input.target_id);
      if (!campaign) throw AppError.notFound(`campaign not found: ${input.target_id}`);
      if (input.rpc_action === "unpublish_campaign") {
        this.campaigns.set(input.target_id, { ...campaign, moderation_hidden: true });
        verb = "unpublish";
      } else {
        this.campaigns.set(input.target_id, { ...campaign, moderation_hidden: false });
        verb = "restore";
      }
    }
    const action: ActionRow = {
      id: uuid(),
      actor_id: input.actor_id,
      action: verb,
      target_type: input.target_type,
      target_id: input.target_id,
      report_id: input.report_id ?? null,
      notes: input.notes ?? null,
      created_at: new Date().toISOString(),
    };
    this.actions.push(action);
    let report_actioned = false;
    if (input.report_id) {
      const r = this.reports.get(input.report_id);
      if (r && (r.status === "open" || r.status === "under_review")) {
        this.reports.set(input.report_id, { ...r, status: "actioned" });
        report_actioned = true;
      }
    }
    return {
      target_type: input.target_type,
      target_id: input.target_id,
      action: input.rpc_action,
      moderation_action_id: action.id,
      report_actioned,
    };
  }

  // --- helpers ---
  seedSong(status = "published"): string {
    const id = uuid();
    this.songs.set(id, { id, artist_id: uuid(), title: "Track", status, published_at: status === "published" ? new Date().toISOString() : null });
    return id;
  }
  seedArtist(suspended = false): string {
    const id = uuid();
    this.artists.set(id, { id, display_name: "Artist", suspended });
    return id;
  }
  seedCampaign(): string {
    const id = uuid();
    this.campaigns.set(id, { id, artist_id: uuid(), title: "EP", status: "scheduled", featured: false, moderation_hidden: false, starts_at: new Date().toISOString(), ends_at: new Date().toISOString(), created_at: new Date().toISOString() });
    return id;
  }
  seedReport(target_type = "song"): string {
    const id = uuid();
    this.reports.set(id, { id, reporter_id: uuid(), target_type, target_id: uuid(), reason: "spam", details: null, status: "open", created_at: new Date().toISOString(), updated_at: new Date().toISOString() });
    return id;
  }
  /** Seed an open report whose target_id is a concrete existing entity. */
  seedReportFor(target_type: string, target_id: string, reason = "copyright"): string {
    const id = uuid();
    this.reports.set(id, { id, reporter_id: uuid(), target_type, target_id, reason, details: null, status: "open", created_at: new Date().toISOString(), updated_at: new Date().toISOString() });
    return id;
  }
  /** Seed a pending featured-placement request against a fresh campaign; returns both ids. */
  seedFeaturedRequest(): { requestId: string; campaignId: string } {
    const campaignId = this.seedCampaign();
    const requestId = uuid();
    const campaign = this.campaigns.get(campaignId)!;
    this.featuredRequests.set(requestId, {
      id: requestId,
      campaign_id: campaignId,
      artist_id: campaign.artist_id,
      status: "pending",
      note: "please feature my EP",
      decision_note: null,
      requested_at: new Date().toISOString(),
      decided_at: null,
      decided_by: null,
    });
    return { requestId, campaignId };
  }
}

async function expectError(fn: () => Promise<unknown>, code: string): Promise<void> {
  try {
    await fn();
    assert.fail(`expected AppError '${code}' but none thrown`);
  } catch (e) {
    assert.equal((e as AppError).code, code);
  }
}

const ADMIN = uuid();

test("unpublish then restore a song (SPEC §23)", async () => {
  const store = new FakeStore();
  const song = store.seedSong("published");

  const un = await svc.setSongRemoval(store, ADMIN, song, "unpublished", "DMCA review");
  assert.equal(un.song.status, "unpublished");
  assert.equal(un.song.published_at, null);
  assert.equal(un.action?.action, "unpublish");

  const re = await svc.restoreSong(store, ADMIN, song, "cleared");
  assert.equal(re.song.status, "published");
  assert.ok(re.song.published_at, "published_at is set on restore");
  assert.equal(re.action?.action, "restore");

  // Two audit rows recorded (unpublish + restore).
  assert.equal(store.actions.length, 2);
});

test("remove a song records a remove_song audit action", async () => {
  const store = new FakeStore();
  const song = store.seedSong("published");
  const res = await svc.setSongRemoval(store, ADMIN, song, "removed");
  assert.equal(res.song.status, "removed");
  assert.equal(store.actions[0]!.action, "remove_song");
  assert.equal(store.actions[0]!.target_id, song);
});

test("restoreSong rejects a song that was never moderator-removed (409)", async () => {
  const store = new FakeStore();
  const song = store.seedSong("processing");
  await expectError(() => svc.restoreSong(store, ADMIN, song), "conflict");
});

test("remove/restore on an unknown song is 404", async () => {
  const store = new FakeStore();
  await expectError(() => svc.setSongRemoval(store, ADMIN, uuid(), "removed"), "not_found");
  await expectError(() => svc.restoreSong(store, ADMIN, uuid()), "not_found");
});

test("suspend then restore an artist account", async () => {
  const store = new FakeStore();
  const artist = store.seedArtist(false);

  const s = await svc.suspendArtist(store, ADMIN, artist, "repeat infringer");
  assert.equal(s.artist.suspended, true);
  assert.equal(s.action?.action, "suspend_artist");

  const r = await svc.restoreArtist(store, ADMIN, artist);
  assert.equal(r.artist.suspended, false);
  assert.equal(r.action?.action, "restore");
});

test("approve featured placement sets featured + audits; revoke clears without audit", async () => {
  const store = new FakeStore();
  const campaign = store.seedCampaign();

  const on = await svc.setCampaignFeatured(store, ADMIN, campaign, true);
  assert.equal(on.campaign.featured, true);
  assert.equal(on.action?.action, "approve_featured");

  const off = await svc.setCampaignFeatured(store, ADMIN, campaign, false);
  assert.equal(off.campaign.featured, false);
  assert.equal(off.action, null);
});

test("dismissing a report records dismiss_report against the report's target", async () => {
  const store = new FakeStore();
  const report = store.seedReport("song");
  const target = store.reports.get(report)!.target_id;

  const res = await svc.reviewReport(store, ADMIN, report, "dismissed", "not a violation");
  assert.equal(res.report.status, "dismissed");
  assert.equal(res.action?.action, "dismiss_report");
  assert.equal(res.action?.target_id, target);
  assert.equal(res.action?.report_id, report);
});

test("actioning a report updates status but does not duplicate an enforcement audit", async () => {
  const store = new FakeStore();
  const report = store.seedReport("song");
  const res = await svc.reviewReport(store, ADMIN, report, "actioned");
  assert.equal(res.report.status, "actioned");
  assert.equal(res.action, null, "enforcement is a separate audited action");
  assert.equal(store.actions.length, 0);
});

test("actioning a copyright takedown unpublishes the song atomically + audits (SPEC §15/§18)", async () => {
  const store = new FakeStore();
  const song = store.seedSong("published");
  const id = uuid();
  store.takedowns.set(id, { id, song_id: song, claimant_name: "x", claimant_email: "x@y.z", claimant_organization: null, complaint_details: "d", status: "open", created_at: new Date().toISOString(), updated_at: new Date().toISOString() });

  const res = await svc.decideTakedown(store, ADMIN, id, "actioned");
  assert.equal(res.takedown.status, "actioned");
  assert.equal(res.enforcement?.action, "unpublish_song");
  assert.equal(store.songs.get(song)!.status, "unpublished", "infringing song unpublished");
  assert.equal(store.songs.get(song)!.published_at, null);
  assert.equal(store.actions.length, 1, "one audit row from the atomic RPC");
  assert.equal(store.actions[0]!.action, "unpublish");
});

test("dismissing a copyright takedown moves nothing (status only, no audit)", async () => {
  const store = new FakeStore();
  const song = store.seedSong("published");
  const id = uuid();
  store.takedowns.set(id, { id, song_id: song, claimant_name: "x", claimant_email: "x@y.z", claimant_organization: null, complaint_details: "d", status: "open", created_at: new Date().toISOString(), updated_at: new Date().toISOString() });

  const res = await svc.decideTakedown(store, ADMIN, id, "dismissed");
  assert.equal(res.takedown.status, "dismissed");
  assert.equal(res.enforcement, null);
  assert.equal(store.songs.get(song)!.status, "published", "song untouched");
  assert.equal(store.actions.length, 0);
});

test("adminBlockUser requires an existing profile and records a block_user audit", async () => {
  const store = new FakeStore();
  await expectError(() => svc.adminBlockUser(store, ADMIN, uuid()), "not_found");

  const user = uuid();
  store.profiles.add(user);
  const res = await svc.adminBlockUser(store, ADMIN, user, "abuse");
  assert.equal(res.action?.action, "block_user");
  assert.equal(res.action?.target_id, user);
});

test("state change still succeeds when the audit append fails (logged, not thrown)", async () => {
  const store = new FakeStore();
  store.breakAudit = true;
  const song = store.seedSong("published");

  const res = await svc.setSongRemoval(store, ADMIN, song, "removed");
  assert.equal(res.song.status, "removed", "authoritative state change persisted");
  assert.equal(res.action, null, "audit append failed gracefully");
});

test("decideFeaturedPlacement APPROVE flips campaigns.featured + records approval (SPEC §11, PHASE6 §3)", async () => {
  const store = new FakeStore();
  const { requestId, campaignId } = store.seedFeaturedRequest();

  const res = await svc.decideFeaturedPlacement(store, ADMIN, {
    request_id: requestId,
    approve: true,
    decision_note: "great fit",
  });

  assert.equal(res.request.status, "approved");
  assert.equal(res.request.decided_by, ADMIN);
  assert.equal(res.campaign?.featured, true);
  assert.equal(store.campaigns.get(campaignId)!.featured, true); // authoritative flip
  assert.equal(res.action?.action, "approve_featured");
  assert.equal(store.actions.length, 1);
});

test("decideFeaturedPlacement DENY leaves featured false and records no approval", async () => {
  const store = new FakeStore();
  const { requestId, campaignId } = store.seedFeaturedRequest();

  const res = await svc.decideFeaturedPlacement(store, ADMIN, {
    request_id: requestId,
    approve: false,
    decision_note: "not this cycle",
  });

  assert.equal(res.request.status, "rejected");
  assert.equal(res.campaign, null);
  assert.equal(store.campaigns.get(campaignId)!.featured, false); // never self-granted
  assert.equal(store.actions.length, 0);
});

test("decideFeaturedPlacement 404s an unknown request and refuses a re-decision (conflict)", async () => {
  const store = new FakeStore();
  await expectError(
    () => svc.decideFeaturedPlacement(store, ADMIN, { request_id: uuid(), approve: true, decision_note: null }),
    "not_found",
  );

  const { requestId } = store.seedFeaturedRequest();
  await svc.decideFeaturedPlacement(store, ADMIN, { request_id: requestId, approve: true, decision_note: null });
  await expectError(
    () => svc.decideFeaturedPlacement(store, ADMIN, { request_id: requestId, approve: false, decision_note: null }),
    "conflict",
  );
});

// --- decideReport: report → queue → atomic takedown (SPEC §15, §18) ---------

test("decideReport ACTION unpublish_song: takes the song down + flips the report atomically", async () => {
  const store = new FakeStore();
  const song = store.seedSong("published");
  const reportId = store.seedReportFor("song", song);

  const res = await svc.decideReport(store, ADMIN, reportId, {
    status: "actioned",
    action: "unpublish_song",
    notes: "infringing upload",
  });

  assert.equal(store.songs.get(song)!.status, "unpublished", "song unpublished");
  assert.equal(store.songs.get(song)!.published_at, null);
  assert.equal(res.report.status, "actioned", "report flipped by the RPC");
  assert.equal(res.enforcement?.report_actioned, true);
  assert.equal(res.enforcement?.moderation_action_id, store.actions[0]!.id);
  assert.equal(store.actions.length, 1, "exactly one audit row (atomic, not duplicated)");
  assert.equal(store.actions[0]!.action, "unpublish");
  assert.equal(store.actions[0]!.report_id, reportId, "audit links the source report");
});

test("decideReport ACTION remove_song records a remove_song verb", async () => {
  const store = new FakeStore();
  const song = store.seedSong("published");
  const reportId = store.seedReportFor("song", song);
  const res = await svc.decideReport(store, ADMIN, reportId, { status: "actioned", action: "remove_song" });
  assert.equal(store.songs.get(song)!.status, "removed");
  assert.equal(res.enforcement?.action, "remove_song");
});

test("decideReport DISMISS closes the report with a dismiss_report audit, moves nothing", async () => {
  const store = new FakeStore();
  const song = store.seedSong("published");
  const reportId = store.seedReportFor("song", song);

  const res = await svc.decideReport(store, ADMIN, reportId, { status: "dismissed", notes: "not a violation" });
  assert.equal(res.report.status, "dismissed");
  assert.equal(res.enforcement, null);
  assert.equal(store.songs.get(song)!.status, "published", "no content moved");
  assert.equal(res.action?.action, "dismiss_report");
  assert.equal(res.action?.report_id, reportId);
});

test("decideReport ACTION suspend_artist suspends the account + flips the report", async () => {
  const store = new FakeStore();
  const artist = store.seedArtist(false);
  const reportId = store.seedReportFor("artist", artist, "impersonation");

  const res = await svc.decideReport(store, ADMIN, reportId, { status: "actioned", action: "suspend_artist" });
  assert.equal(store.artists.get(artist)!.suspended, true);
  assert.equal(res.report.status, "actioned");
  assert.equal(res.action?.action, "suspend_artist");
  assert.equal(res.action?.report_id, reportId);
});

test("decideReport ACTION block_user on a user report flips the report + audits", async () => {
  const store = new FakeStore();
  const user = uuid();
  store.profiles.add(user);
  const reportId = store.seedReportFor("user", user, "inappropriate_content");

  const res = await svc.decideReport(store, ADMIN, reportId, { status: "actioned", action: "block_user" });
  assert.equal(res.report.status, "actioned");
  assert.equal(res.action?.action, "block_user");
  assert.equal(res.action?.target_id, user);
});

test("decideReport rejects an enforcement verb that does not match the report target (bad_request)", async () => {
  const store = new FakeStore();
  const song = store.seedSong("published");
  const reportId = store.seedReportFor("song", song);
  // A song report cannot be actioned with an artist-suspension verb.
  await expectError(
    () => svc.decideReport(store, ADMIN, reportId, { status: "actioned", action: "suspend_artist" }),
    "bad_request",
  );
  assert.equal(store.songs.get(song)!.status, "published", "no state change on a rejected mismatch");
});

test("decideReport requires an enforcement action when actioning", async () => {
  const store = new FakeStore();
  const song = store.seedSong("published");
  const reportId = store.seedReportFor("song", song);
  await expectError(
    () => svc.decideReport(store, ADMIN, reportId, { status: "actioned" }),
    "bad_request",
  );
});

test("decideReport refuses to re-decide an already-terminal report (conflict) and 404s unknown", async () => {
  const store = new FakeStore();
  await expectError(
    () => svc.decideReport(store, ADMIN, uuid(), { status: "dismissed" }),
    "not_found",
  );
  const song = store.seedSong("published");
  const reportId = store.seedReportFor("song", song);
  await svc.decideReport(store, ADMIN, reportId, { status: "dismissed" });
  await expectError(
    () => svc.decideReport(store, ADMIN, reportId, { status: "actioned", action: "unpublish_song" }),
    "conflict",
  );
});

// --- campaign moderation takedown / restore ---------------------------------

test("unpublishCampaign hides it via moderation_hidden + audits; restore reverses", async () => {
  const store = new FakeStore();
  const campaign = store.seedCampaign();

  const down = await svc.unpublishCampaign(store, ADMIN, campaign, "policy violation");
  assert.equal(store.campaigns.get(campaign)!.moderation_hidden, true);
  assert.equal(down.action, "unpublish_campaign");
  assert.equal(store.actions.at(-1)!.action, "unpublish");

  const up = await svc.restoreCampaign(store, ADMIN, campaign);
  assert.equal(store.campaigns.get(campaign)!.moderation_hidden, false);
  assert.equal(up.action, "restore");
});

test("takedownContent maps an unknown target to 404 (RPC not-found) ", async () => {
  const store = new FakeStore();
  await expectError(
    () => svc.unpublishCampaign(store, ADMIN, uuid()),
    "not_found",
  );
});
