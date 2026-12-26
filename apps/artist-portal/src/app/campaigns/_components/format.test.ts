import { describe, expect, it } from "vitest";
import {
  STATUS_LABEL,
  STATUS_TONE,
  computeCampaignCost,
  isReadOnlyStatus,
  isoToLocal,
  localToIso,
  timeRemaining,
  validateWindow,
} from "./format";

describe("campaign format helpers", () => {
  it("validateWindow mirrors the server rule (end must not precede start)", () => {
    expect(validateWindow(null, null)).toBeNull();
    expect(validateWindow("2026-05-01T00:00:00.000Z", "2026-05-02T00:00:00.000Z")).toBeNull();
    expect(validateWindow("2026-05-02T00:00:00.000Z", "2026-05-01T00:00:00.000Z")).toMatch(
      /must not precede/i,
    );
  });

  it("localToIso/isoToLocal round-trip a datetime-local value", () => {
    const iso = localToIso("2026-05-02T10:30");
    expect(iso).not.toBeNull();
    expect(isoToLocal(iso)).toBe("2026-05-02T10:30");
    expect(localToIso("")).toBeNull();
  });

  it("localToIso produces an offset-bearing ISO timestamp the contract accepts", () => {
    const iso = localToIso("2026-05-02T10:30");
    expect(iso).toMatch(/Z$/);
  });

  it("computeCampaignCost always charges 0 tokens and summarises free-unlock exposure", () => {
    expect(computeCampaignCost({ trackCount: 3, freeUnlockCount: 0 })).toMatchObject({
      tokenCharge: 0,
      trackCount: 3,
      freeUnlockCount: 0,
    });
    const promo = computeCampaignCost({ trackCount: 3, freeUnlockCount: 2 });
    expect(promo.tokenCharge).toBe(0);
    expect(promo.note).toMatch(/2 of 3 tracks will be free to unlock/i);
  });

  it("timeRemaining is derived from the server clock, not the device clock", () => {
    const serverNow = "2026-05-01T00:00:00.000Z";
    expect(timeRemaining("2026-05-02T02:00:00.000Z", serverNow)).toMatch(/1d/);
    // Already over relative to the server time → no countdown.
    expect(timeRemaining("2026-04-30T00:00:00.000Z", serverNow)).toBeNull();
    expect(timeRemaining(null, serverNow)).toBeNull();
  });

  it("maps every status to a label and tone, and marks terminal states read-only", () => {
    for (const status of ["draft", "scheduled", "active", "expired", "archived"] as const) {
      expect(STATUS_LABEL[status]).toBeTruthy();
      expect(STATUS_TONE[status]).toBeTruthy();
    }
    expect(isReadOnlyStatus("expired")).toBe(true);
    expect(isReadOnlyStatus("archived")).toBe(true);
    expect(isReadOnlyStatus("active")).toBe(false);
    expect(isReadOnlyStatus("draft")).toBe(false);
  });
});
