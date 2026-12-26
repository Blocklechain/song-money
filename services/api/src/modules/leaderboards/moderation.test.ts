/**
 * Leaderboard-moderation tests (SPEC §23 — moderation permissions / visibility).
 * The flag/remove→hidden, unflag/restore→visible decision is pure; `moderateEntry`
 * flips visibility via a fake store and 404s an unknown submission.
 */
import { describe, it, expect } from "vitest";
import { AppError } from "@songmoney/shared";
import type { LeaderboardQuery } from "@songmoney/contracts";
import { flaggedAfter, moderateEntry } from "./moderation.js";
import type { LeaderboardStore, ProfileRow } from "./store.js";
import type { RankableRow } from "./query.js";

describe("flaggedAfter", () => {
  it("flag/remove hide; unflag/restore reveal", () => {
    expect(flaggedAfter("flag")).toBe(true);
    expect(flaggedAfter("remove")).toBe(true);
    expect(flaggedAfter("unflag")).toBe(false);
    expect(flaggedAfter("restore")).toBe(false);
  });
});

interface AuditRow {
  submissionId: string;
  flagged: boolean;
  actorId: string;
  auditAction: string;
  notes?: string;
}

function fakeStore(known: Set<string>, audit: AuditRow[] = []): LeaderboardStore {
  return {
    resolveChartVersion: async (): Promise<number | null> => 1,
    rankableRows: async (_q: LeaderboardQuery): Promise<RankableRow[]> => [],
    profileByHandle: async (): Promise<ProfileRow | null> => null,
    moderateSubmission: async (
      id: string,
      flagged: boolean,
      actorId: string,
      auditAction: string,
      notes?: string,
    ): Promise<{ exists: boolean }> => {
      if (!known.has(id)) return { exists: false };
      audit.push({ submissionId: id, flagged, actorId, auditAction, notes });
      return { exists: true };
    },
  };
}

describe("moderateEntry", () => {
  const SUB = "33333333-3333-4333-8333-333333333333";
  const ADMIN = "00000000-0000-4000-8000-0000000000aa";

  it("removes an entry → flagged + hidden", async () => {
    const res = await moderateEntry(fakeStore(new Set([SUB])), ADMIN, SUB, "remove");
    expect(res.flagged).toBe(true);
    expect(res.visible).toBe(false);
    expect(res.action).toBe("remove");
  });

  it("restores an entry → visible", async () => {
    const res = await moderateEntry(fakeStore(new Set([SUB])), ADMIN, SUB, "restore");
    expect(res.flagged).toBe(false);
    expect(res.visible).toBe(true);
  });

  it("404s an unknown submission", async () => {
    await expect(moderateEntry(fakeStore(new Set()), ADMIN, SUB, "flag")).rejects.toBeInstanceOf(AppError);
  });

  it("writes a DURABLE audit row with the leaderboard enum action (rootLevelNeed #2 / 0007)", async () => {
    const audit: AuditRow[] = [];
    const store = fakeStore(new Set([SUB]), audit);
    await moderateEntry(store, ADMIN, SUB, "remove", "cheating");
    await moderateEntry(store, ADMIN, SUB, "restore");
    expect(audit).toEqual([
      { submissionId: SUB, flagged: true, actorId: ADMIN, auditAction: "hide_leaderboard_entry", notes: "cheating" },
      { submissionId: SUB, flagged: false, actorId: ADMIN, auditAction: "restore_leaderboard_entry", notes: undefined },
    ]);
  });
});
